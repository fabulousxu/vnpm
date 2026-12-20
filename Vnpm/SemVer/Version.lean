import Vnpm.Data.Utf16
import Std.Data.HashMap

namespace Vnpm.SemVer

def maxSafe : Nat := 9007199254740991

def whitespace (c : Char) : Bool :=
  let n := c.toNat
  (9 ≤ n && n ≤ 13) || (0x2000 ≤ n && n ≤ 0x200a) ||
    [32, 160, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff].contains n

def trim (text : String) : String :=
  ((text.dropWhile whitespace).dropEndWhile whitespace).toString

structure Version where
  major : Nat
  minor : Nat
  patch : Nat
  pre : List String := []
  build : List String := []
  deriving Repr, DecidableEq, Inhabited

def Version.core (v : Version) : String := s!"{v.major}.{v.minor}.{v.patch}"

def Version.format (v : Version) : String :=
  if v.pre.isEmpty then v.core else v.core ++ "-" ++ String.intercalate "." v.pre

def Version.full (v : Version) : String :=
  if v.build.isEmpty then v.format else v.format ++ "+" ++ String.intercalate "." v.build

def decimal? (loose : Bool) (s : String) : Option Nat := do
  guard (loose || !s.startsWith "0" || s == "0")
  let n ← s.toNat?
  guard (n ≤ maxSafe)
  return n

def identifier (s : String) : Bool :=
  !s.isEmpty && s.toList.all (fun c => c.isAlphanum || c == '-')

def prerelease? (loose : Bool) (s : String) : Option (List String) :=
  (s.splitOn ".").mapM fun part => do
    guard (identifier part)
    if let some n := part.toNat? then
      guard (loose || part == "0" || !part.startsWith "0")
      return if n < maxSafe then toString n else part
    return part

def build? (s : String) : Option (List String) := do
  let parts := s.splitOn "."
  guard (parts.all identifier)
  return parts

private def parseSuffix (loose : Bool) (s : String) : Option (List String) := do
  if s.isEmpty then return []
  if s.startsWith "-" then
    if let some parts := prerelease? loose (s.drop 1).toString then return parts
  guard loose
  prerelease? true s

private def patch? (loose : Bool) (text : String) : Option (Nat × List String) := do
  let digits := (text.takeWhile Char.isDigit).toString
  let suffix := (text.drop digits.length).toString
  -- The loose grammar permits an unseparated prerelease. A dot after a
  -- multi-digit patch can therefore leave its last digit as the first ID.
  let split := loose && digits.length > 1 && suffix.startsWith "."
  let n ← decimal? loose (if split then (digits.dropEnd 1).toString else digits)
  let tail := if split then (digits.takeEnd 1).toString ++ suffix else suffix
  return (n, ← parseSuffix loose tail)

def parse (input : String) (loose := false) : Option Version := do
  guard (Utf16.length input ≤ 256)
  let raw := trim input
  let raw := if loose then (raw.dropWhile fun c => c == 'v' || c == '=' || whitespace c).toString
    else (raw.dropPrefix "v").toString
  let core :: rest := raw.splitOn "+" | none
  let build ← match rest with
    | [] => some []
    | [b] => build? b
    | _ => none
  let a :: b :: tail := core.splitOn "." | none
  let major ← decimal? loose a
  let minor ← decimal? loose b
  let (patch, pre) ← patch? loose (String.intercalate "." tail)
  return { major, minor, patch, pre, build }

def valid (text : String) (loose := false) : Option String := (parse text loose).map Version.format

def clean (text : String) (loose := false) : Option String :=
  valid ((trim text).dropWhile (fun c => c == '=' || c == 'v')).toString loose

end Vnpm.SemVer
