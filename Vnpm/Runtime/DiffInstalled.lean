import Vnpm.Api.DiffTarball
import Vnpm.Archive.Installed
import Vnpm.Runtime.Pack
import Vnpm.Runtime.BinLinks

namespace Vnpm.Runtime.DiffInstalled

open Vnpm.Archive Installed Vnpm.Api.DiffTarball

structure Stat where
  mode : Nat
  shared : Option String

/-- POSIX metadata in Lean does not include device, inode or mode bits. -/
def stats (root : System.FilePath) (names : Array String) : IO (Array Stat) := do
  let mut out := #[]
  for i in [0:names.size:128] do
    let batch := names.extract i (i+128)
    let result ← IO.Process.output {
      cmd := "/usr/bin/stat",cwd := some root,
      args := #["--format=%a:%d:%i:%h","--"] ++ batch, inheritEnv := false}
    if result.exitCode != 0 then throw (IO.userError result.stderr)
    for raw in (result.stdout.splitOn "\n").dropLast do
      let [perm,dev,inode,links] := raw.splitOn ":" | throw (IO.userError "invalid stat result")
      let some mode := Tar.number perm.toUTF8 0 perm.length | throw (IO.userError "invalid stat mode")
      let some count := links.toNat? | throw (IO.userError "invalid link count")
      out := out.push ⟨mode,if count > 1 then some (dev ++ ":" ++ inode) else none⟩
  unless out.size == names.size do throw (IO.userError "incomplete stat result")
  return out

def children (root : System.FilePath) (rel : String) : IO (Array String) := do
  let items ← (root / rel).readDir
  let mut out := #[]
  for entry in items.qsort (·.fileName < ·.fileName) do
    if rel.isEmpty && entry.fileName == "node_modules" then continue
    unless safePart entry.fileName do throw (IO.userError "unsupported installed package path")
    out := out.push (Graph.Location.join rel entry.fileName)
  return out

/-- Only top-level bundled slots are added here. A bundled directory then
    contributes its whole subtree, including its own node_modules. Sibling
    .bin paths are outside the package and must not be read. -/
def bundles (root : System.FilePath) : IO (Array String) := do
  let file := root / "package.json"
  let .ok stat ← file.symlinkMetadata.toBaseIO | return #[]
  unless stat.type == .file do return #[]
  if stat.byteSize.toNat > Archive.limit then throw (IO.userError "manifest exceeds archive limit")
  let .ok raw := Json.parse (← IO.FS.readFile file) | return #[]
  let deps := (Package.Normalize.bundled raw).get "bundleDependencies"
  if deps.items.isEmpty then return #[]
  let home := (← IO.getEnv "HOME").getD ""
  let .ok tree ← loadActual {root := root.toString,home} |
    throw (IO.userError "cannot read installed bundle inventory")
  let .ok nodes := Bundles.plan tree | throw (IO.userError "cannot resolve installed bundle list")
  let mut out := #[]
  for n in nodes do
    if n.parent != some "" then continue
    unless Bundles.allowed n.location do throw (IO.userError "unsafe bundle slot")
    let mut dir := root
    for part in (n.location.splitOn "/").dropLast do
      dir := dir / part
      unless (← dir.symlinkMetadata).type == .dir do throw (IO.userError "unsafe bundle parent")
    out := out.push n.location
  return out

/-- Traverse in the breadth-first order of node-tar's job queue. Never
    descend through a symbolic link. As in Pack.collect the directory tree
    must remain stable between lstat, stat, readlink and file reads. -/
def gather (job : Job) : IO (Array Member) := do
  let root ← IO.FS.realPath job.dir
  if root.toString == "/" then throw (IO.userError "invalid installed root")
  let mut level := (← children root "") ++ (← bundles root)
  let mut out := #[]
  let mut inodes : Std.HashMap String Path := {}
  let mut size := 1024
  for _ in [:512] do
    if level.isEmpty then return out
    let modes ← stats root level
    let mut next := #[]
    for name in level, item in modes do
      let parts := name.splitOn "/"
      let path ← if h : safePath parts then pure (Path.mk parts h)
        else throw (IO.userError "unsafe installed path")
      let file := root / name
      let info ← file.symlinkMetadata
      let mode := Pack.portable item.mode (Pack.isBin job.pkg name)
      let value ← match info.type with
        | .dir =>
          next := next ++ (← children root name)
          pure Payload.directory
        | .symlink =>
          let target ← Executables.readTarget file
          if !safeLink path target then continue
          pure (Payload.symbolic target)
        | .file =>
          if let some prior := item.shared.bind (inodes[·]?) then
            pure (Payload.hard prior)
          else
            if let some id := item.shared then inodes := inodes.insert id path
            let bytes ← Pack.checkFile root path
            if size + bytes > Archive.limit then throw (IO.userError "archive exceeds input limit")
            let raw ← IO.FS.readBinFile file
            unless raw.size == bytes do throw (IO.userError "installed package changed during read")
            pure (Payload.file raw)
        | _ => throw (IO.userError "unsupported installed file type")
      let perm := if value.kind == 53 then directoryMode mode else mode
      size := size + Tar.block + Tar.padded value.bytes.size
      if size > Archive.limit then throw (IO.userError "archive exceeds input limit")
      out := out.push ⟨path,perm,value⟩
    level := next
  throw (IO.userError "installed package depth exceeded")

def archive (input : Json) (body : ByteArray) : IO Api.Wire.Reply := do
  if !body.isEmpty then return .error Api.invalid
  let .ok req := job input | return .error Api.invalid
  try
    match ← (System.FilePath.mk req.dir).metadata.toBaseIO with
    | .error (.noFileOrDirectory ..) | .error (.inappropriateType ..) => return .error noPaths
    | .error e => throw e
    | .ok stat => unless stat.type == .dir do return .error noPaths
    return emit (← gather req) Archive.limit
  catch e => return .error {code := "EDIFFPACK",message := e.toString}

end Vnpm.Runtime.DiffInstalled
