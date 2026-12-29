//! Own the whole process group even when the launcher exits before its workers.
use std::io;
use tokio::process::{Child, Command};

pub struct OwnedChild {
    child: Child,
    #[cfg(all(unix, not(target_os = "android")))]
    pgid: Option<libc::pid_t>,
    #[cfg(windows)]
    job: Option<windows::Job>,
}

impl OwnedChild {
    pub fn spawn(command: &mut Command) -> io::Result<Self> {
        #[cfg(all(unix, not(target_os = "android")))]
        command.process_group(0);
        #[cfg(windows)]
        let job = windows::Job::new()?;
        let child = command.kill_on_drop(true).spawn()?;
        #[cfg(windows)]
        job.assign(&child)?;
        Ok(Self {
            #[cfg(all(unix, not(target_os = "android")))]
            pgid: child.id().map(|id| id as libc::pid_t),
            #[cfg(windows)]
            job: Some(job),
            child,
        })
    }

    pub fn child_mut(&mut self) -> &mut Child {
        &mut self.child
    }

    pub async fn terminate(mut self) -> io::Result<()> {
        #[cfg(all(unix, not(target_os = "android")))]
        if let Some(pgid) = self.pgid {
            // SAFETY: process_group(0) made the new child the group leader.
            if unsafe { libc::kill(-pgid, libc::SIGTERM) } == 0 {
                tokio::time::sleep(std::time::Duration::from_millis(150)).await;
            }
        }
        self.kill_tree();
        self.child.wait().await.map(|_| ())
    }

    fn kill_tree(&mut self) {
        #[cfg(all(unix, not(target_os = "android")))]
        if let Some(pgid) = self.pgid.take() {
            // Do not rely on the launcher still being alive.
            unsafe { libc::kill(-pgid, libc::SIGKILL) };
        }
        #[cfg(windows)]
        drop(self.job.take());
        #[cfg(not(any(windows, all(unix, not(target_os = "android")))))]
        let _ = self.child.start_kill();
    }
}

impl Drop for OwnedChild {
    fn drop(&mut self) {
        self.kill_tree();
    }
}

#[cfg(windows)]
mod windows {
    use super::*;
    use std::ffi::c_void;

    // Win32 JOBOBJECT_EXTENDED_LIMIT_INFORMATION. SIZE_T and affinity track pointer width.
    #[repr(C)]
    #[derive(Default)]
    struct BasicLimits {
        time: [i64; 2],
        flags: u32,
        working_set: [usize; 2],
        active_process_limit: u32,
        affinity: usize,
        priority_class: u32,
        scheduling_class: u32,
    }
    #[repr(C)]
    #[derive(Default)]
    struct ExtendedLimits {
        basic: BasicLimits,
        io_counters: [u64; 6],
        memory: [usize; 4],
    }
    const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: u32 = 9;
    const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: u32 = 0x2000;

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn CreateJobObjectW(attributes: *const c_void, name: *const u16) -> isize;
        fn SetInformationJobObject(
            job: isize,
            class: u32,
            info: *const ExtendedLimits,
            len: u32,
        ) -> i32;
        fn AssignProcessToJobObject(job: isize, process: *mut c_void) -> i32;
        fn CloseHandle(handle: isize) -> i32;
    }

    pub(super) struct Job(isize);
    impl Job {
        pub fn new() -> io::Result<Self> {
            // SAFETY: unnamed, non-inheritable job with a single owning handle.
            let handle = unsafe { CreateJobObjectW(std::ptr::null(), std::ptr::null()) };
            if handle == 0 {
                return Err(io::Error::last_os_error());
            }
            let job = Self(handle);
            let mut limits = ExtendedLimits::default();
            limits.basic.flags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            if unsafe {
                SetInformationJobObject(
                    handle,
                    JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
                    &limits,
                    size_of::<ExtendedLimits>() as u32,
                )
            } == 0
            {
                return Err(io::Error::last_os_error());
            }
            Ok(job)
        }

        pub fn assign(&self, child: &Child) -> io::Result<()> {
            let process = child
                .raw_handle()
                .ok_or_else(|| io::Error::other("child exited"))?;
            // SAFETY: both handles are borrowed for this call only.
            if unsafe { AssignProcessToJobObject(self.0, process) } == 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        }
    }

    impl Drop for Job {
        fn drop(&mut self) {
            unsafe { CloseHandle(self.0) };
        }
    }
}

#[cfg(all(test, unix, not(target_os = "android")))]
mod tests {
    use super::*;
    use std::process::Stdio;
    use tokio::{
        io::AsyncReadExt,
        time::{Duration, timeout},
    };

    #[tokio::test]
    async fn group_cleanup_closes_grandchild_pipe_even_after_launcher_exits() {
        for graceful in [false, true] {
            let mut owned = OwnedChild::spawn(
                Command::new("sh")
                    .args(["-c", "(trap '' TERM; printf x; exec sleep 15) & exit 0"])
                    .stdout(Stdio::piped()),
            )
            .unwrap();
            let mut output = owned.child_mut().stdout.take().unwrap();
            assert_eq!(output.read_u8().await.unwrap(), b'x');
            owned.child_mut().wait().await.unwrap();
            if graceful {
                owned.terminate().await.unwrap();
            } else {
                drop(owned);
            }
            let mut buf = [0];
            assert_eq!(
                timeout(Duration::from_secs(2), output.read(&mut buf))
                    .await
                    .unwrap()
                    .unwrap(),
                0
            );
        }
    }
}
