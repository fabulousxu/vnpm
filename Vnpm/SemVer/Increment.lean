import Vnpm.SemVer.Order

namespace Vnpm.SemVer

inductive PreBase where
  | zero | one | omitted
  deriving BEq, Repr, Inhabited

def PreBase.initial (base : PreBase) : String :=
  if base == .one then "1" else "0"

/-- Only IDs stored as numbers by the JS parser can carry an increment. -/
def nextCounter (id : String) : Option String := do
  let n ← id.toNat?
  guard (n < maxSafe)
  return toString (n + 1)

/-- Increment the rightmost numeric ID, leaving the other IDs in place. -/
def bumpCounter : List String → Option (List String)
  | [] => none
  | s :: rest => match bumpCounter rest with
    | some tail => some (s :: tail)
    | none => (nextCounter s).map (· :: rest)

-- The npm check for the component immediately after the requested prefix
-- uses JavaScript isNaN, including exponents and prefixed integers.
private def numericId (s : String) : Bool := Id.run do
  let lower := s.toLower
  for (head, valid) in [("0x", fun c : Char => c.isDigit || ('a' ≤ c && c ≤ 'f')),
      ("0b", fun c => c == '0' || c == '1'), ("0o", fun c => '0' ≤ c && c ≤ '7')] do
    if lower.startsWith head then
      return s.length > 2 && (lower.drop 2).toString.toList.all valid
  if s == "Infinity" || s == "-Infinity" then return true
  let digits := fun (s : String) => (s.dropPrefix "-").toString.toNat?.isSome
  match lower.splitOn "e" with
  | [n] => return digits n
  | [a,b] => return digits a && digits b
  | _ => return false

def nextPre (pre : List String) (id : String) (base : PreBase) (loose : Bool) :
    Option (List String) := do
  guard (!id.isEmpty || base != .omitted)
  guard (id.isEmpty || (prerelease? loose id).isSome)
  let bumped ← match bumpCounter pre with
    | some bumped => some bumped
    | none => do
      guard (base != .omitted || id != String.intercalate "." pre)
      pure (pre ++ [base.initial])
  if id.isEmpty then return bumped
  let parts := id.splitOn "."
  if (bumped.take parts.length).map idRank == parts.map idRank &&
      bumped[parts.length]?.any numericId then return bumped
  return if base == .omitted then parts else parts ++ [base.initial]

def Version.majorRelease (v : Version) : Version :=
  let major := if v.minor != 0 || v.patch != 0 || v.pre.isEmpty then v.major + 1 else v.major
  { major, minor := 0, patch := 0 }

def Version.minorRelease (v : Version) : Version :=
  let minor := if v.patch != 0 || v.pre.isEmpty then v.minor + 1 else v.minor
  { major := v.major, minor, patch := 0 }

def Version.patchRelease (v : Version) : Version :=
  { major := v.major, minor := v.minor, patch := if v.pre.isEmpty then v.patch + 1 else v.patch }

/-- The returned version is the public value of semver.inc. The library's
    mutable object retains its build metadata internally, but its .version
    string never includes that metadata. -/
def increment (v : Version) (release : String) (loose := false)
    (id := "") (base := PreBase.zero) : Option Version := do
  match release with
  | "major" => return v.majorRelease
  | "minor" => return v.minorRelease
  | "patch" => return v.patchRelease
  | "release" =>
    guard (!v.pre.isEmpty)
    return { v with pre := [], build := [] }
  | _ =>
    let start : Version ← match release with
      | "premajor" => some { major := v.major + 1, minor := 0, patch := 0 }
      | "preminor" => some { major := v.major, minor := v.minor + 1, patch := 0 }
      | "prepatch" => some { v with patch := v.patch + 1, pre := [] }
      | "prerelease" => some (if v.pre.isEmpty then v.patchRelease else v)
      | "pre" => some v
      | _ => none
    let pre ← nextPre start.pre id base loose
    return { start with pre, build := [] }

def inc (raw release : String) (loose := false) (id := "") (base := PreBase.zero) :
    Option String := do
  let v ← parse raw loose
  return (← increment v release loose id base).format

end Vnpm.SemVer
