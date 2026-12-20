import Vnpm.Data.Uuid

namespace Vnpm.Cidr

def decimal (s : String) (maxValue : Nat) : Bool :=
  s.toNat?.any (fun n => n ≤ maxValue && toString n == s)

def address4 (s : String) : Bool :=
  let bytes := s.splitOn "."
  bytes.length == 4 && bytes.all (decimal · 255)

def v4 (s : String) : Bool :=
  match s.splitOn "/" with
  | [addr,bits] => address4 addr && decimal bits 32
  | _ => false

private def word (s : String) : Bool :=
  !s.isEmpty && s.length ≤ 4 && s.toList.all Uuid.hex

private def groups (s : String) := if s.isEmpty then [] else s.splitOn ":"

private def address6 (raw : String) : Bool := Id.run do
  let zones := raw.splitOn "%"
  if zones.length > 2 then return false
  if let some zone := zones[1]? then
    unless !zone.isEmpty && zone.toList.all Char.isAlphanum do return false
  let addr := zones.headD ""
  let (left,right,compressed) ← match addr.splitOn "::" with
    | [p] => pure ([],groups p,false)
    | [a,b] => pure (groups a,groups b,true)
    | _ => return false
  if !left.all word then return false
  let mut count := left.length + right.length
  if address4 (right.getLast?.getD "") then
    unless right.dropLast.all word do return false
    count := count + 1
  else unless right.all word do return false
  return if compressed then count < 8 else count == 8

def v6 (s : String) : Bool :=
  match s.splitOn "/" with
  | [addr,bits] => address6 addr && decimal bits 128
  | _ => false

def parse (s : String) : Nat :=
  if v4 s then 4 else if v6 s then 6 else 0

def split (values : List String) : List String :=
  match values.filter (!·.isEmpty) with
  | [one] =>
    let parts := one.splitOn ","
    parts.headD "" :: parts.tail.map (fun s => (s.dropWhile Char.isWhitespace).toString)
  | many => many

def validate (items : List String) : Except String (List String) := Id.run do
  let list := split items
  match list.find? (!v4 ·) with
  | none => return .ok list
  | some cidr =>
    if v6 cidr then return .error s!"CIDR whitelist can only contain IPv4 addresses, {cidr} is IPv6"
    return .error s!"CIDR whitelist contains invalid CIDR entry: {cidr}"

end Vnpm.Cidr
