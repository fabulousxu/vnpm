import Vnpm.Cache.Index
import Vnpm.Runtime.Digest
import Vnpm.Runtime.Stamp

namespace Vnpm.Runtime.DiskCache

open Integrity Cache System

def clock : IO Int := do return (← Std.Time.Timestamp.now).toMillisecondsSinceUnixEpoch.val

def child (root : FilePath) (parts : List String) := parts.foldl (· / ·) root

/-- Refuse existing symlinks in the cache hierarchy. The configured parent
    directory and the absence of concurrent path substitution are assumed. -/
def type? (path : FilePath) : IO (Option IO.FS.FileType) := do
  match ← path.symlinkMetadata.toBaseIO with
  | .ok stat =>
    if stat.type == .symlink then throw (IO.userError s!"refusing cache symlink: {path}")
    return some stat.type
  | .error (.noFileOrDirectory ..) => return none
  | .error e => throw e

def directory (root : FilePath) (parts : List String) (create := false) : IO Bool := do
  if !root.isAbsolute || root.toString == "/" then throw (IO.userError s!"invalid cache root: {root}")
  let mut current := root
  for name in "" :: parts do
    if !name.isEmpty then
      if name.contains '/' || name == ".." || name == "." then throw (IO.userError "invalid cache segment")
      current := current / name
    match ← type? current with
    | some .dir => pure ()
    | none =>
      if !create then return false
      IO.FS.createDirAll current
    | _ => throw (IO.userError s!"not a cache directory: {current}")
  return true

def pathFor (root : FilePath) (parts : List String) (create := false) : IO (Option FilePath) := do
  let some last := parts.getLast? | throw (IO.userError "missing cache path")
  if last.isEmpty || last.contains '/' || last == ".." || last == "." then
    throw (IO.userError "invalid cache filename")
  unless ← directory root parts.dropLast create do return none
  let path := child root parts
  match ← type? path with
  | some .file => return some path
  | none => return if create then some path else none
  | _ => throw (IO.userError s!"not a regular cache file: {path}")

def readIndex (path : FilePath) : IO (List Entry) := do
  let mut entries := #[]
  for line in (← IO.FS.readFile path).splitOn "\n" do
    let claimed :: payload :: _ := line.splitOn "\t" | continue
    if payload.isEmpty then continue
    let measured := Binary.hex (← digest .sha1 payload.toUTF8)
    if let some entry := validRow claimed measured payload then entries := entries.push entry
  return entries.toList

def lookup (root : FilePath) (key : String) : IO (Option Entry) := do
  let parts := bucket (← digest .sha256 key.toUTF8)
  let some path ← pathFor root parts | return none
  return Cache.find key (← readIndex path)

def entries (root : FilePath) : IO Index := do
  unless ← directory root ["index-v5"] do return {}
  let mut result := {}
  for a in ← (root / "index-v5").readDir do
    if (← type? a.path) != some .dir then continue
    for b in ← a.path.readDir do
      if (← type? b.path) != some .dir then continue
      for file in ← b.path.readDir do
        if (← type? file.path) != some .file then continue
        result := Cache.index (← readIndex file.path) result
  return result

def read (root : FilePath) (sri : String) (size : Option Nat := none)
    (limit : Option Nat := none) : IO (Except Integrity.Error Verified) := do
  let expected := Integrity.parse sri
  let some alg := strongest expected | return .error invalid
  let mut error : Integrity.Error := ⟨"ENOENT", "No matching content found for " ++ sri⟩
  for hash in expected do
    if hash.alg != alg then continue
    let some parts := content hash | continue
    let some path ← pathFor root parts | continue
    if let some cap := limit then
      if (← path.metadata).byteSize.toNat > cap then
        return .error ⟨"EAPISIZE", "Cached content exceeds size limit"⟩
    let bytes ← IO.FS.readBinFile path
    if let some wanted := size then
      if wanted != 0 && wanted != bytes.size then
        let msg := s!"Bad data size: expected inserted data to be {wanted} bytes, but got {bytes.size} instead"
        error := ⟨"EBADSIZE", msg⟩
        continue
    let measured ← measure alg bytes
    match accept expected bytes measured with
    | .ok checked => return .ok checked
    | .error _ => error := ⟨"EINTEGRITY", s!"Integrity verification failed for {hash.render} ({path})"⟩
  return .error error

def get (root : FilePath) (key : String) : IO (Except Integrity.Error (Entry × Verified)) := do
  let some e ← lookup root key | return .error ⟨"ENOENT", "No cache entry for " ++ key ++ " found in " ++ root.toString⟩
  return (← read root e.integrity).map (e, ·)

end Vnpm.Runtime.DiskCache

namespace Vnpm.Runtime.DiskCache

open Integrity Cache System

def prepare (root : FilePath) : IO Unit := do
  let some tagFile ← pathFor root ["CACHEDIR.TAG"] true | throw (IO.userError "missing cache root")
  match ← (IO.FS.Handle.mk tagFile .writeNew).toBaseIO with
  | .ok handle =>
    handle.putStr Cache.tag
    handle.flush
  | .error (.alreadyExists ..) => pure ()
  | .error e => throw e

def insert (root : FilePath) (e : Entry) : IO Unit := do
  prepare root
  let parts := bucket (← digest .sha256 e.key.toUTF8)
  let some path ← pathFor root parts true | throw (IO.userError "missing index directory")
  let payload := e.encode.render
  let checksum := Binary.hex (← digest .sha1 payload.toUTF8)
  let handle ← IO.FS.Handle.mk path .append
  handle.lock
  try
    handle.putStr ("\n" ++ checksum ++ "\t" ++ payload)
    handle.flush
  finally
    handle.unlock

/-- Use a same-filesystem staging file and only publish an index reference
    once the entire payload has been placed at its content address. -/
def store (root : FilePath) (data : ByteArray) (alg := Algorithm.sha512) : IO Hash := do
  let h ← measure alg data
  let some parts := content h | throw (IO.userError "invalid digest output")
  prepare root
  let _ ← directory root ["tmp"] true
  let some path ← pathFor root parts true | throw (IO.userError "missing cache directory")
  if (← type? path).isSome then
    if (← path.metadata).byteSize.toNat == data.size then
      if (← IO.FS.readBinFile path) == data then return h
  let stage := root / "tmp" / (← uuid)
  let handle ← IO.FS.Handle.mk stage .writeNew
  try
    handle.write data
    handle.flush
    IO.FS.rename stage path
  catch err =>
    IO.FS.removeFile stage
    throw err
  return h

def put (root : FilePath) (key : String) (data : ByteArray) (metadata : Option Json := none)
    (time : Option Int := none) (alg := Algorithm.sha512) : IO Entry := do
  let h ← store root data alg
  let e : Entry := {key, integrity := h.render, time := time.getD (← clock), size := some data.size, metadata}
  insert root e
  return e

def forget (root : FilePath) (key : String) (time : Option Int := none) : IO Unit := do
  insert root {key, integrity := "", time := time.getD (← clock)}

end Vnpm.Runtime.DiskCache
