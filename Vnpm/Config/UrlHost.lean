import Vnpm.Config.Numeric
import Vnpm.Data.Cidr
import Vnpm.Data.Uri
import Vnpm.Data.Idna

namespace Vnpm.Config.Url

def defaultPort : String → Option Nat
  | "ftp" => some 21
  | "http" | "ws" => some 80
  | "https" | "wss" => some 443
  | _ => none

def special (scheme : String) : Bool := scheme == "file" || (defaultPort scheme).isSome

def portText (scheme : String) (port : Nat) : Option String := do
  guard (port ≤ 65535)
  return if defaultPort scheme == some port then "" else ":" ++ toString port

/-- Port syntax is always decimal. Stop as soon as an integer exceeds
    the largest representable value, including when reading IPv4. -/
def boundedDigits (base top : Nat) (s : String) : Option Nat :=
  s.toList.foldlM (fun n c => do
    let next ← Numeric.append base n c
    guard (next ≤ top)
    return next) 0

def port (scheme digits : String) : Option String := do
  if digits.isEmpty then return ""
  portText scheme (← boundedDigits 10 65535 digits)

namespace IPv4

def number (part : String) : Option Nat := do
  guard (!part.isEmpty)
  let (base, body) := if part.startsWith "0x" then (16, (part.drop 2).toString)
    else if part.startsWith "0" && part.length > 1 then (8, (part.drop 1).toString)
    else (10, part)
  boundedDigits base 4294967295 body

/-- Earlier components contribute one octet each. The last one occupies
    all remaining octets. -/
def pack : List Nat → Option Nat
  | [a] => if a < 4294967296 then some a else none
  | [a,b] => if a < 256 ∧ b < 16777216 then some (a * 16777216 + b) else none
  | [a,b,c] => if a < 256 ∧ b < 256 ∧ c < 65536 then
      some (a * 16777216 + b * 65536 + c) else none
  | [a,b,c,d] => if a < 256 ∧ b < 256 ∧ c < 256 ∧ d < 256 then
      some (a * 16777216 + b * 65536 + c * 256 + d) else none
  | _ => none

def octets (n : Nat) :=
  [n / 16777216, n / 65536 % 256, n / 256 % 256, n % 256]

def canonical (host : String) : Option String := do
  let parts := (host.dropSuffix ".").toString.splitOn "."
  let last := parts.getLast?.getD ""
  if last.isEmpty || !(last.toList.all Char.isDigit ||
      (last.startsWith "0x" && (last.drop 2).toString.toList.all Uuid.hex)) then
    return host
  guard (parts.length ≤ 4)
  let n ← pack (← parts.mapM number)
  return String.intercalate "." ((octets n).map toString)

end IPv4

namespace IPv6

def word (s : String) : Option Nat := do
  guard (1 ≤ s.length ∧ s.length ≤ 4)
  boundedDigits 16 65535 s

/-- The last two 16-bit words may be written as a strict dotted quad. -/
def groups (s : String) (allowV4 : Bool) : Option (List Nat) := do
  if s.isEmpty then return []
  let parts := s.splitOn ":"
  guard (parts.length ≤ 8)
  let last := parts.getLast?.getD ""
  if allowV4 && Cidr.address4 last then
    let [a,b,c,d] ← (last.splitOn ".").mapM String.toNat? | none
    return (← parts.dropLast.mapM word) ++ [256*a+b, 256*c+d]
  parts.mapM word

def expand (left right : List Nat) : Option (List Nat) := do
  let count := left.length + right.length
  guard (count < 8)
  return left ++ List.replicate (8-count) 0 ++ right

def parse (s : String) : Option (List Nat) := do
  match s.splitOn "::" with
  | [plain] =>
    let ns ← groups plain true
    guard (ns.length = 8)
    return ns
  | [a,b] => expand (← groups a false) (← groups b true)
  | _ => none

def zeros (ns : List Nat) := (ns.takeWhile (· == 0)).length

/-- Start and length of the first longest zero run. The input to the
    serializer consists of exactly eight words. -/
def longest : List Nat → Nat × Nat
  | [] => (0,0)
  | x :: xs =>
    let best := longest xs
    let here := zeros (x :: xs)
    if here < best.2 then (best.1+1,best.2) else (0,here)

def join (ns : List Nat) :=
  String.intercalate ":" (ns.map fun n => String.ofList (Nat.toDigits 16 n))

def render (ns : List Nat) : String :=
  let (i,n) := longest ns
  if n < 2 then join ns
  else join (ns.take i) ++ "::" ++ join (ns.drop (i+n))

end IPv6

def forbiddenHost (c : Char) : Bool :=
  c.toNat == 0 || " \t\r\n#/:<>?@[\\]^|".contains c

def forbiddenDomain (c : Char) : Bool :=
  forbiddenHost c || c.toNat ≤ 32 || c.toNat == 127 || c == '%'

def hostname (raw : String) (isSpecial : Bool) : Option String := do
  if !isSpecial then
    guard (!raw.toList.any forbiddenHost)
    return Uri.escape raw ""
  let name ← Idna.ascii (← Uri.decode raw)
  guard (!name.isEmpty && !name.toList.any forbiddenDomain)
  IPv4.canonical name

/-- A file authority admits neither a port delimiter nor user info.
    A bracketed address must close before the port. -/
def hostPort (scheme raw : String) : Option String := do
  if raw.startsWith "[" then
    let [address,tail] := (raw.drop 1).toString.splitOn "]" | none
    let name := "[" ++ IPv6.render (← IPv6.parse address) ++ "]"
    if tail.isEmpty then return name
    guard (scheme != "file" && tail.startsWith ":")
    return name ++ (← port scheme (tail.drop 1).toString)
  if raw.isEmpty && (scheme == "file" || !special scheme) then return ""
  let first :: rest := raw.splitOn ":" | none
  guard (!first.isEmpty)
  let host ← hostname first (special scheme)
  if scheme == "file" then
    guard rest.isEmpty
    return if host == "localhost" then "" else host
  match rest with
  | [] => return host
  | [digits] => return host ++ (← port scheme digits)
  | _ => none

end Vnpm.Config.Url
