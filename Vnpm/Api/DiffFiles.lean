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

/-- Every output name occurs once, and the order names exactly the keys
    of the map. Carry the invariant in the accumulator of the tar reader. -/
def Valid (idx : Diff.Index) : Prop :=
  idx.order.toList.Nodup ∧ ∀ k, k ∈ idx.order.toList ↔ k ∈ idx.refs

theorem empty_valid : Valid {} := by simp [Valid]

theorem put_valid {idx : Diff.Index} (consistent : Valid idx) (name : String) (file : Diff.File) :
    Valid (idx.put name file) := by
  obtain ⟨distinct,keys⟩ := consistent
  by_cases present : name ∈ idx.refs
  · simp only [Valid, Diff.Index.put]
    have h := (keys name).mpr present
    constructor
    · simpa [present] using distinct
    · intro k
      by_cases eq : name = k
      · subst k
        simp [present,h]
      · simpa [present,eq,Ne.symm eq] using keys k
  · simp only [Valid,Diff.Index.put]
    constructor
    · have missing := mt (keys name).mp present
      simp [present,List.nodup_append,distinct]
      intro key mem same
      subst key
      exact missing (by simpa using mem)
    · intro k
      have hk : k ∈ idx.order ↔ k ∈ idx.refs := by simpa using keys k
      simp [present,hk]
      grind

theorem add_valid {idx next : Diff.Index} {rules : List Diff.Filter} {h : Tar.Header}
    {bytes : ByteArray} (valid : Valid idx) (ok : add rules idx h bytes = .ok next) : Valid next := by
  unfold add at ok
  split at ok
  · cases ok; exact valid
  · cases eq : key h.name <;> simp [eq,bind,Except.bind,pure,Except.pure] at ok
    subst next
    exact put_valid valid _ _

def step (filters : List Diff.Filter) (idx : {i // Valid i}) (h : Tar.Header)
    (bytes : ByteArray) : Except String {i // Valid i} :=
  match ok : add filters idx.val h bytes with
  | .error e => .error e
  | .ok next => .ok ⟨next,add_valid idx.property ok⟩

def checked (filters : List Diff.Filter) (bytes : ByteArray) :=
  Tar.fold bytes (⟨{},empty_valid⟩ : {i // Valid i}) (step filters)

def index (filters : List Diff.Filter) (bytes : ByteArray) : Except String Diff.Index :=
  (checked filters bytes).map Subtype.val

theorem index_valid {filters : List Diff.Filter} {bytes : ByteArray} {idx : Diff.Index}
    (ok : index filters bytes = .ok idx) : Valid idx := by
  unfold index at ok
  cases eq : checked filters bytes with
  | error e => simp [eq,Except.map] at ok
  | ok a =>
    simp [eq,Except.map] at ok
    exact ok ▸ a.property

def read (filters : List Diff.Filter) (bytes : ByteArray) : Except String Json := do
  encode (← index filters bytes)

def reply (filters : List Diff.Filter) (decoded : Except String ByteArray) : Wire.Reply :=
  match decoded.bind (read filters) with
  | .ok data => .ok {metadata := data}
  | .error message => .error {code := "EDIFFUNTAR",message}

end Vnpm.Api.DiffFiles
