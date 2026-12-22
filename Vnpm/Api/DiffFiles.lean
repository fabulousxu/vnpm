import Vnpm.Api.Wire
import Vnpm.Diff.Files

namespace Vnpm.Api.DiffFiles

open Vnpm.Archive

def rules : Json → Except Error (List Diff.Filter)
  | .arr paths => paths.mapM fun
    | .str path => .ok (Diff.filterFor path)
    | _ => .error invalid
  | _ => .error invalid

/-- These keys are inert JS Map labels. Retain dots inside the name and
    the empty label for a file in the tar root. Never extract these names. -/
def label (name : String) := ((name.dropWhile (· != '/')).drop 1).toString

def key (name : String) : Except String String :=
  match Vnpm.Archive.path name with
  | .error message => .error message
  | .ok _ =>
    if (label name).startsWith "/" then .error "unsafe archive key" else .ok (label name)

/-- node-tar defaults an empty type to File. It treats a file ending in
    a slash as a directory. Hard links and symbolic links are not files. -/
def eligible (filters : List Diff.Filter) (h : Tar.Header) :=
  (h.kind == 48 || h.kind == 0) && !h.name.isEmpty && !h.name.endsWith "/" &&
    Diff.matchesName filters h.name

def add (filters : List Diff.Filter) (idx : Diff.Index) (h : Tar.Header)
    (bytes : ByteArray) : Except String Diff.Index := do
  if !eligible filters h then return idx
  let name ← key h.name
  return idx.put name (Diff.contents bytes (h.mode % 4096))

def row (idx : Diff.Index) (name : String) : Except String Json :=
  match idx.refs[name]? with
  | some file => .ok (.arr [.str name,.str file.content,.str file.mode])
  | none => .error "missing archive entry"

def encode (idx : Diff.Index) : Except String Json := do
  return .arr (← idx.order.toList.mapM (row idx))

def read (filters : List Diff.Filter) (bytes : ByteArray) : Except String Json := do
  encode (← Tar.fold bytes ({} : Diff.Index) (add filters))

def reply (filters : List Diff.Filter) (decoded : Except String ByteArray) : Wire.Reply :=
  match decoded.bind (read filters) with
  | .ok data => .ok {metadata := data}
  | .error message => .error {code := "EDIFFUNTAR",message}

end Vnpm.Api.DiffFiles
