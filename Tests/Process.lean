import Vnpm.Proofs.Process
import Vnpm.Runtime.Posix

namespace Tests.Process

open Vnpm Lifecycle.Process

def run : IO Unit := do
  let path := [("PATH","bin:/usr/bin:/bin")]
  unless candidates "./cmd" path == ["./cmd"] &&
      candidates "sh" path == ["bin/sh","/usr/bin/sh","/bin/sh"] &&
      candidates "sh" [("PATH",":x:")] == ["sh","x/sh","sh"] do
    throw (IO.userError "unexpected child executable lookup")
  let some (tools,argv,vars) := Runtime.Posix.inputs "/tmp" "sh" ["", "a b", "字"] (("X", "a=b") :: path)
    | throw (IO.userError "valid process vector rejected")
  unless tools == #["bin/sh", "/usr/bin/sh", "/bin/sh"] && argv == #["sh", "", "a b", "字"] &&
      vars == #["X=a=b","PATH=bin:/usr/bin:/bin"] do throw (IO.userError "POSIX vector conversion")
  for n in [0, 1, 15, 127, 128, 255, 4294967297] do
    let wanted := if 1 ≤ n && n ≤ 127 then some n else none
    unless (Runtime.Posix.signal? n).map UInt32.toNat == wanted do
      throw (IO.userError "signal conversion")
  IO.FS.withTempDir fun dir => do
    IO.FS.createDir (dir / "bin")
    let file := dir / "bin" / "script"
    IO.FS.writeFile file "#!/bin/sh\nprintf '%s' \"$VALUE\" > observed\nexit 7\n"
    let cwd := dir.toString
    let invoke := fun cmd => Runtime.Posix.run cwd "sh" ["-c",cmd] path
    for (dir',shell,args,env) in
        [(cwd ++ "\x00suffix", "sh", ["-c","touch forbidden"], path),
         (cwd, "sh\x00suffix", ["-c","touch forbidden"], path),
         (cwd, "sh", ["-c","touch forbidden\x00suffix"], path),
         (cwd, "sh", ["-c","touch forbidden"], ("X=Y","value")::path),
         (cwd, "sh", ["-c","touch forbidden"], ("","value")::path),
         (cwd, "sh", ["-c","touch forbidden"], ("PATH","/bin\x00:/tmp")::path),
         (cwd, "sh", ["-c","touch forbidden"], ("X\x00","value")::path),
         (cwd, "sh", ["-c","touch forbidden"], ("X","value\x00")::path)] do
      unless (← Runtime.Posix.capture dir' shell args env).status == .failed 22 &&
          !(← (dir / "forbidden").pathExists) do
        throw (IO.userError "malformed POSIX input reached captured process")
      unless (← Runtime.Posix.run dir' shell args env) == .failed 22 &&
          !(← (dir / "forbidden").pathExists) do
        throw (IO.userError "malformed POSIX input reached child")
    unless (← invoke "exit 143") == .exited 143 &&
        (← invoke "kill -TERM $$") == .signaled 15 &&
        (← invoke "exit 127") == .exited 127 &&
        (← Runtime.Posix.run cwd "./missing" [] path) == .failed 2 &&
        (← Runtime.Posix.run cwd "./bin/script" [] path) == .failed 13 do
      throw (IO.userError "spawn failure, signal, or explicit exit lost")
    IO.Prim.setAccessRights file 0o755
    unless (← Runtime.Posix.run cwd "script" [] (("VALUE","kept")::path)) == .exited 7 &&
        (← IO.FS.readFile (dir / "observed")) == "kept" do
      throw (IO.userError "child PATH, cwd, environment or exit status")
    let capture := fun body => Runtime.Posix.capture cwd "sh" ["-c",body] path
    let big ← capture "read input && exit 7; head -c 131073 /dev/zero >&2; head -c 196601 /dev/zero; exit 143"
    unless big.status == .exited 143 && big.stdout.size == 196601 && big.stderr.size == 131073 &&
        big.stdout.data.all (· == 0) && big.stderr.data.all (· == 0) do
      throw (IO.userError "captured child: stdin, exit status or concurrent drains")
    let child ← capture "echo out; echo err >&2; kill -TERM $$"
    unless child.status == .signaled 15 && child.stdout == "out\n".toUTF8 && child.stderr == "err\n".toUTF8 &&
        (← Runtime.Posix.capture cwd "missing" [] path).status == .failed 2 &&
        (← Runtime.Posix.capture cwd "sh" ["-c","exit 0\x00"] path).status == .failed 22 do
      throw (IO.userError "captured child status, streams or spawn errors")
  IO.println "Foreground process lookup, spawn failure, exit and signal distinctions passed."

end Tests.Process
