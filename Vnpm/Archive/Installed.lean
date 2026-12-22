import Vnpm.Archive.Pack

namespace Vnpm.Archive.Installed

/-- libnpmdiff compares an installed tree without running lifecycle scripts.
    A directory header is observable here, unlike a packlist file list. -/
inductive Payload where
  | file (data : ByteArray)
  | directory
  | symbolic (text : String)
  | hard (first : Path)

structure Member where
  path : Path
  mode : Nat
  value : Payload

def Payload.kind : Payload → UInt8
  | .file _ => 48
  | .directory => 53
  | .symbolic _ => 50
  | .hard _ => 49

def Payload.target : Payload → String
  | .symbolic text => text
  | .hard path => "package/" ++ path.text
  | _ => ""

def Payload.bytes : Payload → ByteArray
  | .file data => data
  | _ => .empty

def Member.directory (m : Member) := m.value.kind == 53
def Member.label (m : Member) :=
  "package/" ++ m.path.text ++ if m.directory then "/" else ""

/-- Permit parent traversal only in the leading segment, and at most to
    the package root. Never interpret an internal symlink when walking up. -/
def relative (depth : Nat) : List String → Bool
  | [] => true
  | "" :: rest | "." :: rest => relative depth rest
  | ".." :: rest => depth > 0 && relative (depth-1) rest
  | parts => parts.all fun p => p == "" || p == "." || safePart p

def safeLink (path : Path) (target : String) :=
  !target.isEmpty && !target.startsWith "/" &&
    relative (path.parts.length - 1) (target.splitOn "/")

def admissible (m : Member) : Bool :=
  m.mode ≤ 0o7777 && match m.value with
  | .file data => data.size < 0o100000000000
  | .symbolic target => safeLink m.path target
  | _ => true

def directoryMode (mode : Nat) :=
  let mask := Pack.portable mode false
  mask ||| ((mask &&& 0o444) >>> 2)

def entry (m : Member) : ByteArray :=
  let name := Writer.split m.label
  let link := m.value.target
  let data := m.value.bytes
  let pax := name.extended || link.utf8ByteSize > 100 || link.utf8ByteSize != link.length
  let pre := if pax then Writer.extensionFields m.label data.size link m.directory else .empty
  pre ++ Writer.headerFields name m.mode data.size m.value.kind link m.directory ++
    Writer.paddedBytes data

def encode (members : Array Member) (bound : Nat) : Except String ByteArray := do
  let mut out := ByteArray.empty
  for m in members do
    if out.size + m.value.bytes.size + 1536 > bound then throw "archive exceeds output limit"
    out := out ++ entry m
  if out.size + 1024 > bound then throw "archive exceeds output limit"
  return out ++ Writer.zeroes 1024

abbrev View := String × Nat × UInt8 × String × ByteArray

def Member.view (m : Member) : View :=
  (m.label,m.mode,m.value.kind,m.value.target,m.value.bytes)

def inspect (bytes : ByteArray) : Except String (Array View) :=
  Tar.foldMembers bytes #[] fun acc h link data => .ok (acc.push (h.name,h.mode,h.kind,link,data))

/-- Validate the entire view including link targets before releasing bytes. -/
def write (members : Array Member) (bound : Nat) : Except String ByteArray :=
  if !members.all admissible then .error "invalid installed package member"
  else match encode members bound with
    | .error e => .error e
    | .ok bytes =>
      match inspect bytes with
      | .error e => .error e
      | .ok read =>
        if bytes.size ≤ bound ∧ read = members.map Member.view then .ok bytes
        else .error "installed archive round trip failed"

end Vnpm.Archive.Installed
