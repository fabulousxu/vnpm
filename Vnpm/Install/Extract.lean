import Vnpm.Archive.Content
import Vnpm.Archive.Pack
import Vnpm.Integrity.Recorded

namespace Vnpm.Install.Extract

open Vnpm.Archive Integrity

/-- When a lock or manifest supplies an integrity claim, extraction must
    consume checked bytes matching that very claim. -/
def allowed (claim : Option String) (payload : Payload) : Bool :=
  match claim, payload with
  | none, _ => true
  | some _, .measured .. => false
  | some sri, .checked verified => matchesDigest (parse sri) verified.measured

structure Source where
  claim : Option String
  payload : Payload
  valid : allowed claim payload = true

def authorize (claim : Option String) (payload : Payload) : Except Integrity.Error Source :=
  if h : allowed claim payload then .ok ⟨claim, payload, h⟩ else .error invalid

def mode (archived mask processMask : Nat) (executable : Bool) (minimum := 0o666) : Nat :=
  let permitted := (archived ||| minimum) &&& (0o777 ^^^ (mask % 512))
  let created := (permitted ||| 0o600) &&& (0o777 ^^^ (processMask % 512))
  (created ||| (if executable then 0o111 else 0)) % 512

structure Member where
  path : Archive.Path
  bytes : ByteArray
  mode : Nat

/-- Ignore names already saw a real .npmignore for the directory. If
    .gitignore came first, a later .npmignore replaces it in place. -/
def destination (p : Archive.Path) (seen : Std.HashSet String) : Except String (Option Archive.Path) := do
  if p.parts.getLast? != some ".gitignore" then return some p
  let parts := p.parts.dropLast ++ [".npmignore"]
  if seen.contains (String.intercalate "/" parts) then return none
  if h : safePath parts then return some ⟨parts, h⟩
  throw "unsafe ignore file"

def members (entries : Array Entry) (pkg : Json) (mask processMask : Nat)
    (forceBins : Bool) (allowGitIgnore := false) (minimum := 0o666) : Except String (Array Member) := do
  let mut seen : Std.HashSet String := {}
  let mut out := #[]
  for e in entries do
    if e.directory then continue
    let some target ← (if allowGitIgnore then pure (some e.path) else destination e.path seen) | continue
    if e.path.parts.getLast? == some ".npmignore" then seen := seen.insert e.path.text
    let exe := forceBins && Pack.isBin pkg e.originalName
    out := out.push ⟨target, e.bytes, mode e.mode mask processMask exe minimum⟩
  return out

end Vnpm.Install.Extract
