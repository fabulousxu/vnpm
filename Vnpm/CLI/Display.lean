import Vnpm.Config.Redact
import Vnpm.Data.Json

namespace Vnpm.CLI.Display

/-- Apply the default per-item redaction before merging JSON output. Keep
    primitive types and array order. A collision between redacted keys takes
    the last value, as when parsing npm's redacted JSON string. -/
def redactItem : Json → Json
  | .str s => .str (Config.redact s)
  | .arr items => .arr (items.map redactItem)
  | .obj fields => Json.object (fields.map fun field => (Config.redact field.1, redactItem field.2))
  | value => value
termination_by value => sizeOf value
decreasing_by
  · decreasing_tactic
  · rename_i membership
    have smaller := List.sizeOf_lt_of_mem membership
    cases field
    simp at smaller ⊢
    omega

def control (c : Char) : Bool :=
  let n := c.toNat
  n ≤ 8 || n == 12 || (14 ≤ n && n ≤ 31) || (127 ≤ n && n ≤ 159)

/-- SGR escape sequences have at most eight digits/semicolons between
    the opening bracket and the final m (lib/utils/format.js). -/
def sgr (rest : List Char) : Bool := Id.run do
  let '[' :: body := rest | return false
  for c in body.take 9 do
    if c == 'm' then return true
    if !c.isDigit && c != ';' then return false
  return false

def allowed (c : Char) (rest : List Char) := !control c || (c == '\x1b' && sgr rest)

def visible (c : Char) : Char :=
  Char.ofNat (if c.toNat ≤ 31 then c.toNat + 64 else c.toNat - 64)

def escape : List Char → String → String
  | [], out => out
  | c :: cs, out =>
    let out := if allowed c cs then out.push c else (out.push '^').push (visible c)
    escape cs out

def format (s : String) : String :=
  let text := if s.toList.any control then escape s.toList "" else s
  text.replace "\r\n" "\n"

end Vnpm.CLI.Display
