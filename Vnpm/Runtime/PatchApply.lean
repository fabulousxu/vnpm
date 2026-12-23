import Vnpm.Patch.Apply
import Vnpm.Runtime.Patches
import Vnpm.Runtime.Transaction
import Vnpm.Data.Utf8
import Vnpm.Install.Command

namespace Vnpm.Runtime.PatchApply

open Config Vnpm.Patch

def failure (msg : String) : Graph.Error := ⟨"EPATCHFAILED",msg⟩

/-- Caller supplies a newly staged directory. Existing files are replaced
    without opening them for writing or following symbolic links. -/
def edit (root : System.FilePath) (f : File) (file : Patch.Target) :
    ExceptT Graph.Error IO Unit := do
  let rel := file.path.text
  let path := root / rel
  let parents ← Transaction.parents root rel
  let kind ← if parents then Transaction.kind path else pure none
  let mut mode := none
  let mut prior := none
  if let some k := kind then
    if file.kind == .create then throw (failure ("patch adds a file that already exists: " ++ file.label))
    if k != .file then throw ⟨"EPATCHUNSAFE","unsafe patch target: " ++ rel⟩
    if (← path.symlinkMetadata).byteSize.toNat > 64 * 1024 * 1024 then
      throw (failure ("patch target exceeds 64 MiB: " ++ rel))
    let some bits := (← Pack.modes root [rel])[0]? | throw (failure "patch target mode unavailable")
    mode := some bits
    prior := some (Utf8.decode (← IO.FS.readBinFile path))
  let changed ← match update f file prior with
    | .error msg => throw (failure msg)
    | .ok value => pure value
  if prior.isSome then IO.FS.removeFile path
  if let some text := changed then
    unless parents do
      let mut dir : System.FilePath := root
      for name in file.path.parts.dropLast do
        dir := dir / name
        match ← Transaction.kind dir with
        | none => IO.FS.createDir dir
        | some .dir => pure ()
        | _ => throw ⟨"EPATCHUNSAFE","unsafe patch directory: " ++ rel⟩
    let out ← IO.FS.Handle.mk path .writeNew
    out.putStr text
    out.flush
    if let some bits := mode then IO.Prim.setAccessRights path (bits % 512).toUInt32

structure Error extends Graph.Error where
  file : Option String := none

def Error.render (cfg : Layers) (e : Error) : CLI.Result := Id.run do
  let r := CLI.commandError cfg e.code e.message
  let some path := e.file | return r
  let key := CLI.paint (cfg.string "color" == "always") "94" "39"
  let stderr := CLI.logLines cfg "error" (key "code" ++ " " ++ e.code) ++
    CLI.logLines cfg "error" (key "file" ++ " " ++ path) ++
    CLI.logLines cfg "error" e.message ++ CLI.exitLog cfg
  return {r with stderr}

def applyTo (root : System.FilePath) (data : ByteArray) : ExceptT Error IO Unit := do
  let patches ← match Patch.parse (Utf8.decode data) with
    | .error msg => throw ⟨⟨"",msg⟩,none⟩
    | .ok files => pure files
  for f in patches do
    match target f with
    | .error msg => throw ⟨⟨"EPATCHUNSAFE",msg⟩,some (label f)⟩
    | .ok (some dest) =>
      if let .error e ← (edit root f dest).run then throw ⟨e,some dest.label⟩
    | .ok none => pure ()

def mismatch (path : String) : Graph.Error :=
  ⟨"EPATCHINTEGRITY","patch file " ++ path ++ " does not match the recorded integrity"⟩

def linked (name : String) : Graph.Error :=
  failure ("Cannot skip the failed patch for " ++ name ++ " under install-strategy=linked. " ++
    "Fix the patch or install with a different strategy.")

def reasonLine (name path reason : String) :=
  "failed to apply " ++ path ++ " to " ++ name ++ ": " ++ reason

def unsynced (name : String) :=
  name ++ " was installed unpatched; package.json still declares " ++
    "this patch, so the lockfile is out of sync and `npm ci` will fail until the patch is fixed or its " ++
    "patchedDependencies entry is removed"

/-- Check the on-disk registration again before applying the exact bytes
    already measured during resolution. -/
def confirm (root : String) (p : Resolver.Patches.Patch) : IO (Except Graph.Error Unit) := do
  let .ok file := Resolver.Patches.validate root p.path | return .error (Resolver.Patches.escapeError p.path)
  let current ← Patches.reader root p.path file
  return do
    let now ← current
    if now.integrity != p.integrity || now.content != p.content then
      throw (mismatch p.path)

def ignored (cfg : Layers) (name path reason : String) :=
  Install.Command.warning cfg "patch" (reasonLine name path reason) ++
  Install.Command.warning cfg "patch" (unsynced name)

end Vnpm.Runtime.PatchApply
