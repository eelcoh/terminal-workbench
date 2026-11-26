//! Private socket aliases for hosts whose sshd cannot reach Band's state folder.
use std::collections::BTreeMap;
use std::fs;
use std::io::{self, Read, Write};
use std::net::Shutdown;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{FileTypeExt, MetadataExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

struct PrivateDirectory(PathBuf);

impl Drop for PrivateDirectory {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn is_endpoint(name: &str) -> bool {
    name == "service.rpc"
        || name.strip_suffix(".ctl").is_some_and(|id| {
            !id.is_empty()
                && id.len() <= 40
                && id
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || b"-_".contains(&byte))
        })
}

fn owned_socket(path: &Path, uid: u32) -> bool {
    fs::symlink_metadata(path).is_ok_and(|meta| meta.uid() == uid && meta.file_type().is_socket())
}

fn copy(mut from: &UnixStream, mut to: &UnixStream) {
    if io::copy(&mut from, &mut to).is_err() {
        let _ = from.shutdown(Shutdown::Both);
        let _ = to.shutdown(Shutdown::Both);
    } else {
        let _ = to.shutdown(Shutdown::Write);
    }
}

fn connect(client: UnixStream, target: PathBuf, active: Arc<AtomicUsize>, uid: u32) {
    struct Connection(Arc<AtomicUsize>);
    impl Drop for Connection {
        fn drop(&mut self) {
            self.0.fetch_sub(1, Ordering::Relaxed);
        }
    }

    let slot = Connection(active);
    let _ = thread::Builder::new().spawn(move || {
        let _slot = slot;
        if !owned_socket(&target, uid) {
            return;
        }
        if let Ok(peer) = UnixStream::connect(target) {
            // BSD may pass the listener's nonblocking flag to accepted sockets.
            if client.set_nonblocking(false).is_err() {
                return;
            }
            thread::scope(|scope| {
                scope.spawn(|| copy(&client, &peer));
                copy(&peer, &client);
            });
        }
    });
}

pub fn serve(state: &Path) -> io::Result<()> {
    let state = fs::canonicalize(state)?;
    // SAFETY: geteuid has no arguments or side effects.
    let uid = unsafe { libc::geteuid() };
    let meta = fs::metadata(&state)?;
    if !meta.is_dir()
        || meta.uid() != uid
        || meta.mode() & 0o022 != 0
        || !owned_socket(&state.join("service.rpc"), uid)
    {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            "Band state must be a private user-owned directory with a service socket",
        ));
    }

    let mut template = *b"/tmp/band-relay-XXXXXX\0";
    // SAFETY: mkdtemp receives a mutable, NUL-terminated template and creates it privately.
    if unsafe { libc::mkdtemp(template.as_mut_ptr().cast()) }.is_null() {
        return Err(io::Error::last_os_error());
    }
    let directory = PrivateDirectory(PathBuf::from(
        std::str::from_utf8(&template[..template.len() - 1]).expect("ASCII temporary path"),
    ));

    let stopped = Arc::new(AtomicBool::new(false));
    let done = stopped.clone();
    thread::Builder::new().spawn(move || {
        let _ = io::copy(&mut io::stdin().lock().take(u64::MAX), &mut io::sink());
        done.store(true, Ordering::Release);
    })?;
    let active = Arc::new(AtomicUsize::new(0));
    let mut listeners = BTreeMap::new();
    let mut first = true;
    let mut next_scan = Instant::now();
    while !stopped.load(Ordering::Acquire) {
        if Instant::now() >= next_scan {
            next_scan = Instant::now() + Duration::from_millis(250);
            let mut endpoints = fs::read_dir(&state)?
                .filter_map(Result::ok)
                .filter_map(|entry| entry.file_name().into_string().ok())
                .filter(|name| is_endpoint(name) && owned_socket(&state.join(name), uid))
                .collect::<std::collections::BTreeSet<_>>();
            listeners.retain(|name: &String, _| {
                if endpoints.remove(name) {
                    true
                } else {
                    let _ = fs::remove_file(directory.0.join(name));
                    false
                }
            });
            for name in endpoints {
                let path = directory.0.join(&name);
                let listener = UnixListener::bind(&path)?;
                fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
                listener.set_nonblocking(true)?;
                listeners.insert(name, listener);
            }
            if first {
                println!("{}", directory.0.display());
                io::stdout().flush()?;
                first = false;
            }
        }
        let mut ready: Vec<_> = listeners
            .values()
            .map(|listener| libc::pollfd {
                fd: listener.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            })
            .collect();
        // SAFETY: the vector holds ready.len() initialized pollfd records.
        if unsafe { libc::poll(ready.as_mut_ptr(), ready.len() as _, 200) } <= 0 {
            continue;
        }
        for ((name, listener), event) in listeners.iter().zip(ready) {
            if event.revents & libc::POLLIN != 0 {
                if let Ok((stream, _)) = listener.accept() {
                    if active.load(Ordering::Relaxed) < 1024 {
                        active.fetch_add(1, Ordering::Relaxed);
                        connect(stream, state.join(name), active.clone(), uid);
                    }
                }
            }
        }
    }
    Ok(())
}
