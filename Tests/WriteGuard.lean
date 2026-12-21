import Vnpm.Runtime.Write

namespace Tests.WriteGuard

open System Vnpm.Runtime

private def check (good : Bool) (why : String) : IO Unit := do
  unless good do throw (IO.userError ("file guard: " ++ why))

private def mustFail (op : IO Unit) (why : String) : IO Unit := do
  let .error _ ← op.toBaseIO | throw (IO.userError ("unexpected write: " ++ why))

private def link (target path : FilePath) : IO Unit := do
  let out ← IO.Process.output {
    cmd := "/usr/bin/ln", args := #["-s","--",target.toString,path.toString], inheritEnv := false}
  check (out.exitCode == 0) out.stderr

/-- Use the actual preparation and commit calls. Make changes synchronously
    between the two observations, without a timing-dependent race. -/
private def redirected (root : FilePath) : IO Unit := do
  let a := root / "a"
  let b := root / "b"
  let path := root / "config"
  let stage := root / "pending"
  for file in [a,b] do IO.FS.writeFile file "old"
  link a path
  let dest ← WriteGuard.prepare path (some "old")
  IO.FS.writeFile stage "pending"
  IO.FS.removeFile path
  link b path
  mustFail (WriteGuard.commit path dest stage (some "old") none) "same data at another target"
  check ((← IO.FS.readFile a) == "old" && (← IO.FS.readFile b) == "old" &&
    (← IO.FS.readFile stage) == "pending") "redirected link"
  replaceFile path (some "old") "new" none
  check ((← IO.FS.readFile b) == "new" && (← path.symlinkMetadata).type == .symlink)
    "stable file link"
  updateFile path "new" "manifest"
  check ((← IO.FS.readFile b) == "manifest") "stable in-place link"
  removeFileIfPresent path (some "manifest")
  check (!(← path.pathExists) && (← IO.FS.readFile b) == "manifest") "remove link only"

private def newTarget (root : FilePath) : IO Unit := do
  let a := root / "a"
  let b := root / "b"
  let dir := root / "dir"
  let path := dir / "config"
  let stage := a / "staged"
  IO.FS.createDir a
  IO.FS.createDir b
  link a dir
  let dest ← WriteGuard.prepare path none
  IO.FS.writeFile stage "pending"
  IO.FS.removeFile dir
  link b dir
  mustFail (WriteGuard.commit path dest stage none none) "changed parent"
  check (!(← (a / "config").pathExists) && !(← (b / "config").pathExists) &&
    (← IO.FS.readFile stage) == "pending") "redirected parent"
  let dest ← WriteGuard.prepare path none
  IO.FS.writeFile path ""
  mustFail (WriteGuard.commit path dest stage none none) "new empty occupant"
  check ((← IO.FS.readFile path).isEmpty) "preserve empty file"

private def changed (root : FilePath) : IO Unit := do
  let file := root / "nested" / "config"
  let stage := root / "nested" / "stage"
  replaceFile file none "old" none
  let dest ← WriteGuard.prepare file (some "old")
  IO.FS.writeFile stage "pending"
  IO.FS.writeFile file "changed"
  mustFail (WriteGuard.commit file dest stage (some "old") none) "changed data"
  mustFail (replaceFile file (some "old") "new" none) "stale rewrite"
  mustFail (updateFile file "old" "new") "stale update"
  mustFail (removeFileIfPresent file (some "old")) "stale delete"
  let bad := FilePath.mk (file.toString ++ "\x00extra")
  mustFail (replaceFile bad (some "changed") "truncated" none) "truncated path"
  mustFail (updateFile bad "changed" "truncated") "truncated update"
  mustFail (removeFileIfPresent bad (some "changed")) "truncated delete"
  check ((← IO.FS.readFile file) == "changed") "unrelated writes"
  IO.FS.removeFile file
  mustFail (WriteGuard.commit file dest stage (some "old") none) "removed original"
  check (!(← file.pathExists)) "missing file revived"
  link (root / "absent") file
  mustFail (replaceFile file none "new" none) "dangling link"
  mustFail (replaceFile root none "new" none) "directory"
  check (!(← (root / "absent").pathExists)) "dangling target created"

def run : IO Unit := do
  IO.FS.withTempDir redirected
  IO.FS.withTempDir newTarget
  IO.FS.withTempDir changed
  IO.println "Checked replacement, same-content retargeting, new parents, stale and invalid paths passed."

end Tests.WriteGuard
