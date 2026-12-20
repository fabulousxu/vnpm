import Vnpm.Config.Input

namespace Vnpm.Lifecycle.Process

inductive Status where
  | exited (code : Nat)
  | signaled (number : Nat)
  | failed (errno : Nat)
  deriving Repr, BEq

/-- Decode the native wait boundary. POSIX reserves eight bits for a
    normal exit. Signals and spawn failures have independent tags. -/
def decode (raw : Nat) : Status :=
  if raw < 256 then .exited raw
  else if raw < 512 then .signaled (raw - 256)
  else .failed (raw - 512)

/-- Search the child's PATH, not the CLI process's PATH. Relative entries
    resolve in the selected package's directory after chdir. -/
def candidates (tool : String) (env : Config.Environment) : List String :=
  if tool.contains '/' then [tool]
  else ((env.lookup "PATH").getD "/usr/bin:/bin").splitOn ":" |>.map fun dir =>
    if dir.isEmpty then tool else dir ++ "/" ++ tool

/-- Linux names used in command-failed diagnostics for piped children. -/
def signalName (n : Nat) : String :=
  (["","SIGHUP","SIGINT","SIGQUIT","SIGILL","SIGTRAP","SIGABRT","SIGBUS","SIGFPE","SIGKILL",
    "SIGUSR1","SIGSEGV","SIGUSR2","SIGPIPE","SIGALRM","SIGTERM","SIGSTKFLT","SIGCHLD","SIGCONT",
    "SIGSTOP","SIGTSTP","SIGTTIN","SIGTTOU","SIGURG","SIGXCPU","SIGXFSZ","SIGVTALRM","SIGPROF",
    "SIGWINCH","SIGIO","SIGPWR","SIGSYS"][n]?).getD ("signal " ++ toString n)

/-- Signals handled during the filesystem phase of Arborist reify on Linux.
    The OS still reports an uncatchable kill as a signal. -/
def trapped (number : Nat) : Bool :=
  [1,2,3,5,6,12,14,15,16,24,25,26,29,30,31].contains number

end Vnpm.Lifecycle.Process
