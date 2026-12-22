import Vnpm.Package.Normalize

namespace Vnpm.Archive

/-- Path components used by the POSIX package reader. No filesystem resolution
    is performed here. The package's first directory is removed separately. -/
def safePart (s : String) : Bool :=
  !s.isEmpty && s != "." && s != ".." && !s.contains '/' && !s.contains '\\' &&
    !s.contains ':' && !s.contains '\x00'

def safePath (parts : List String) := !parts.isEmpty && parts.all safePart

structure Path where
  parts : List String
  valid : safePath parts = true
  deriving Repr

def Path.text (p : Path) := String.intercalate "/" p.parts

def path (name : String) : Except String (Option Path) := do
  let first :: rest := name.splitOn "/" | return none
  if first != "." && !safePart first then throw "unsafe archive root"
  let parts := rest.filter fun s => !s.isEmpty && s != "."
  if parts.isEmpty then return none
  if h : safePath parts then return some ⟨parts, h⟩
  throw "unsafe archive path"

structure Entry where
  path : Path
  mode : Nat
  bytes : ByteArray
  directory : Bool := false
  regular : Bool := true
  source : Option String := none

/-- The original member name is only used for matching diff filters. Never
    resolve it on disk. Use the validated path for all path operations. -/
def Entry.originalName (e : Entry) := e.source.getD ("package/" ++ e.path.text)

namespace Tar

def block := 512

def rawString (bytes : ByteArray) (start length : Nat) : Option String := do
  let slice := bytes.extract start (start + length)
  let stop := slice.data.findIdx (· == 0)
  String.fromUTF8? (slice.extract 0 stop)

def number (head : ByteArray) (start len : Nat) : Option Nat := do
  if head[start]? == some 128 then
    return (head.extract (start+1) (start+len)).data.foldl (fun n b => 256*n + b.toNat) 0
  let digits := (← rawString head start len).trimAscii.toString
  let mut n := 0
  for c in digits.toList do
    guard ('0' ≤ c && c ≤ '7')
    n := 8 * n + (c.toNat - 48)
  return n

def checksum (head : ByteArray) : Nat := Id.run do
  let mut total := 0
  for i in [:head.size] do
    total := total + if i >= 148 && i < 156 then 32 else head[i]!.toNat
  return total

structure Header where
  name : String
  mode : Nat
  size : Nat
  kind : UInt8
  deriving Repr

def header (head : ByteArray) : Option Header := do
  guard (head.size == block && number head 148 8 == some (checksum head))
  let name ← rawString head 0 100
  let mode ← number head 100 8
  let size ← number head 124 12
  let kind ← head[156]?
  let mut dir := ""
  if (← rawString head 257 6) == "ustar" then
    dir ← rawString head 345 155
  return ⟨if dir.isEmpty then name else dir ++ "/" ++ name, mode, size, kind⟩

structure Extension where
  name : Option String := none
  link : Option String := none
  size : Option Nat := none
  deriving Repr

/-- PAX record lengths count bytes, including the length and newline. -/
def pax (bytes : ByteArray) (initial : Extension := {}) : Except String Extension := do
  let mut info := initial
  let mut offset := 0
  for _ in [:bytes.size+1] do
    if offset == bytes.size then return info
    let mut n := 0
    for j in [offset:min (offset + 20) bytes.size] do
      let byte := bytes[j]!.toNat
      if byte == 32 then break
      if byte < 48 || byte > 57 then throw "invalid PAX length"
      n := 10*n + (byte - 48)
    let start := offset + (toString n).length + 1
    if start + 2 > offset + n || offset + n > bytes.size ||
        bytes[start-1]? != some 32 || bytes[offset+n-1]? != some 10 then throw "truncated PAX record"
    let some record := String.fromUTF8? (bytes.extract start (offset+n-1)) | throw "invalid PAX data"
    if let some name := record.dropPrefix? "path=" then info := {info with name := some name.toString}
    if let some dest := record.dropPrefix? "linkpath=" then info := {info with link := some dest.toString}
    if let some value := record.dropPrefix? "size=" then
      let some size := value.toString.toNat? | throw "invalid PAX size"
      info := {info with size := some size}
    offset := offset + n
  throw "invalid PAX data"

def padded (n : Nat) := ((n + block - 1) / block) * block

/-- The listing and extraction views share header decoding and byte limits.
    Only inspect an entry after checking the header and payload length. -/
def foldMembers {α : Type} (bytes : ByteArray) (init : α)
    (step : α → Header → String → ByteArray → Except String α) : Except String α := do
  let mut results := init
  let mut offset := 0
  let mut extra : Extension := {}
  let mut global : Extension := {}
  for _ in [:bytes.size / block + 1] do
    if offset == bytes.size && offset != 0 then return results
    let head := bytes.extract offset (offset + block)
    if head.size == block && head.data.all (· == 0) then return results
    let some h := header head | throw "invalid tar header"
    let isExtension := [120, 103, 76, 75].contains h.kind
    let size := if isExtension then h.size else extra.size.getD (global.size.getD h.size)
    let start := offset + block
    offset := start + padded size
    if offset > bytes.size then throw "truncated tar entry"
    let payload := bytes.extract start (start + size)
    if h.kind == 120 then
      extra ← pax payload extra
    else if h.kind == 103 then
      let info ← pax payload global
      global := {info with name := none,link := none}
    else if h.kind == 76 then
      let some name := rawString payload 0 payload.size | throw "invalid GNU long path"
      extra := {extra with name := some name}
    else if h.kind == 75 then
      extra := {extra with link := rawString payload 0 payload.size}
    else
      let name := extra.name.getD h.name
      let target := if h.kind == 49 || h.kind == 50 then
        extra.link.getD ((rawString head 157 100).getD "") else ""
      extra := {}
      results ← step results {h with name, size} target payload
  throw "invalid tar block layout"

def fold {α : Type} (bytes : ByteArray) (init : α)
    (step : α → Header → ByteArray → Except String α) : Except String α :=
  foldMembers bytes init fun acc h _ data => step acc h data

/-- Read regular files and directories only. Like pacote, do not follow or
    materialize symlinks or hard links. -/
def read (bytes : ByteArray) : Except String (Array Entry) :=
  fold bytes #[] fun results h payload => do
    if ![0, 48, 53, 55].contains h.kind then return results
    let some path ← path h.name | return results
    let directory := h.kind == 53 || h.name.endsWith "/"
    return results.push {
      path, mode := h.mode, bytes := payload, directory,
      regular := h.kind == 48, source := some h.name}

def manifest (entries : Array Entry) : Except String Json := do
  let some file := entries.findRev? (fun e => !e.directory && e.path.parts == ["package.json"]) |
    throw "package.json missing from archive"
  let some raw := String.fromUTF8? file.bytes | throw "invalid package.json encoding"
  let pkg ← Json.parseFile raw
  return Package.Normalize.withBins pkg

end Tar
end Vnpm.Archive
