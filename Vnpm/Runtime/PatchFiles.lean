import Vnpm.Patch.Create
import Vnpm.Runtime.PatchEdit
import Vnpm.Data.Utf8

namespace Vnpm.Runtime.PatchFiles

open Patch.Create System

structure Snapshot where
  files : Files := {}
  size : Nat := 0

def visit (root : FilePath) (rel : String) (initial : Snapshot) : Nat → IO Snapshot
  | 0 => throw (IO.userError "Patch directory depth exceeded")
  | fuel+1 => do
    let mut s := initial
    for item in ← (root / rel).readDir do
      let path := Graph.Location.join rel item.fileName
      let stat ← item.path.symlinkMetadata
      if stat.type == .dir && !["node_modules",".git"].contains item.fileName then
        s ← visit root path s fuel
      if stat.type != .file then continue
      if !(Archive.safePart item.fileName) || item.fileName.any (fun c => c == '\t' || c == '\r' || c == '\n') then
        throw (IO.userError ("Unsupported patch filename: " ++ path))
      let size := s.size + stat.byteSize.toNat
      if size > Runtime.Archive.limit then throw (IO.userError "Patch inputs too large")
      let content ← IO.FS.readBinFile item.path
      if content.size != stat.byteSize.toNat then throw (IO.userError ("Changed patch input: " ++ path))
      s := ⟨s.files.insert path (Utf8.decode content),size⟩
    return s

def read (root : FilePath) : IO Files := do
  Transaction.requireRoot root
  return (← visit root "" {} 512).files

def original (data : Extract.PackageFiles) : Files :=
  data.files.foldl (init := {}) fun files entry =>
    files.insert entry.path.text (Utf8.decode entry.bytes)

end Vnpm.Runtime.PatchFiles
