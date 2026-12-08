//! A run is going on when someone holds the core's runner lock: the holder wrote its pid into
//! `runner.lock`, and /proc/locks lists that pid's exclusive flock. Read only: the lock itself is
//! never taken here (that would make the timer skip a tick).
use std::path::Path;

/// Whether /proc/locks lists an exclusive flock of [pid] (waiters, "->" lines, don't count).
pub fn flock_held_by(proc_locks: &str, pid: i64) -> bool {
    proc_locks.lines().any(|line| {
        let f: Vec<&str> = line.split_whitespace().collect();
        f.len() >= 6 && f[0] != "->" && f[1] == "FLOCK" && f[3] == "WRITE" && f[4].parse::<i64>().ok() == Some(pid)
    })
}

/// The pid the lock file names (empty when released).
pub fn pid(lock: &Path) -> Option<i64> {
    std::fs::read_to_string(lock).ok()?.trim().parse().ok()
}

/// The pid holding the lock at [lock], if any; [proc_locks]: /proc/locks' text (tests).
pub fn holder(lock: &Path, proc_locks: Option<&str>) -> Option<i64> {
    let pid = pid(lock)?;
    let held = match proc_locks {
        Some(text) => flock_held_by(text, pid),
        None => flock_held_by(&std::fs::read_to_string("/proc/locks").ok()?, pid),
    };
    held.then_some(pid)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn proc_locks() {
        let locks = "1: POSIX  ADVISORY  WRITE 4242 00:2a:100 0 EOF\n2: FLOCK  ADVISORY  WRITE 4243 00:2a:101 0 EOF\n2: -> FLOCK  ADVISORY  WRITE 4244 00:2a:101 0 EOF\n";
        assert!(flock_held_by(locks, 4243));
        assert!(!flock_held_by(locks, 4242));
        assert!(!flock_held_by(locks, 4244));
        let dir = std::env::temp_dir().join(format!("pw-lock-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("runner.lock");
        std::fs::write(&file, "4243\n").unwrap();
        assert_eq!(holder(&file, Some(locks)), Some(4243));
        std::fs::write(&file, "").unwrap();
        assert_eq!(holder(&file, Some(locks)), None, "released: the file is empty");
        std::fs::write(&file, "4242\n").unwrap();
        assert_eq!(holder(&file, Some(locks)), None, "a stale pid");
        assert_eq!(holder(&dir.join("missing"), Some(locks)), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// Against a real flock(2) held by this process.
    #[test]
    fn real_flock() {
        use std::os::fd::AsRawFd;
        let dir = std::env::temp_dir().join(format!("pw-lock-real-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("runner.lock");
        std::fs::write(&file, format!("{}\n", std::process::id())).unwrap();
        assert_eq!(holder(&file, None), None);
        let f = std::fs::File::open(&file).unwrap();
        assert_eq!(unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) }, 0);
        assert_eq!(holder(&file, None), Some(std::process::id() as i64));
        drop(f);
        assert_eq!(holder(&file, None), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
