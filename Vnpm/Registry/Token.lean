import Vnpm.Registry.Membership
import Vnpm.Registry.Mfa
import Vnpm.Package.Update

namespace Vnpm.Registry.Token

open Config Address Http

def endpoint := "/-/npm/v1/tokens"

def initial (base : String) := joinUrl base endpoint

/-- Only a cursor for the same token collection is usable. The server
    cannot turn a listing into a credentialed request for another path. -/
def nextPage (base href : String) : Option String := do
  let start ← Address.parse (initial base)
  let raw := if (href.toLower.startsWith "http://" || href.toLower.startsWith "https://") then href
    else joinUrl base href
  let u ← Address.parse raw
  guard (sameOrigin start u && start.path == u.path && !raw.contains '#')
  return u.format

abbrev Rows := List (Option Json)

structure Page where
  rows : Rows
  next : Option String

def missing (o : Option Json) (property : String) : String :=
  let value := if o.isNone then "undefined" else "null"
  s!"Cannot read properties of {value} (reading '{property}')"

def page (body : Json) : Except String Page := do
  if body == .null then throw (missing (some body) "objects")
  let urls := body.get? "urls"
  let some nav := urls | throw (missing urls "next")
  if nav == .null then throw (missing urls "next")
  let raw := nav.get "next"
  let next ← if !Package.Update.truthy raw then pure none
    else do
      let some link := raw.string? | throw "Invalid link in token response"
      pure (some link)
  let rows := match body.get? "objects" with
    | some (.arr items) => items.map some
    | other => [other]
  return ⟨rows,next⟩

def part (s : String) (n : Nat) := (s.take n).toString

def unique (key : String) (others : List String) (n : Nat) : Bool :=
  others.all fun other => part other n != part key n

def lengths (key : String) := List.range' 6 (key.length - 6)

/-- Try prefix lengths in ascending order. A full duplicate or a key
    that is a prefix of another key retains its full length. -/
def short (key : String) (others : List String) : String :=
  match (lengths key).find? (unique key others) with
  | some n => part key n
  | none => key

private def row (item : Option Json) : Except String Json := do
  let some obj := item | throw (missing item "key")
  if obj == .null then throw (missing item "key")
  return obj

private def keyOf (item : Option Json) (prop : String) : Except String Json := do
  let obj ← row item
  let some key := obj.get? "key" | throw (missing none prop)
  if key == .null then throw (missing (some key) prop)
  return key

def entries (rows : Rows) : Except String (List Json) := do
  let mut out := #[]
  for (item,i) in rows.zipIdx do
    let obj ← row item
    let kind := match obj with
      | .str _ => "string" | .num _ => "number" | .bool _ => "boolean" | _ => ""
    if !kind.isEmpty then throw s!"Cannot create property 'id' on {kind} '{Inspect.asString obj}'"
    let key ← keyOf item "length"
    let mut id := key
    if let .str s := key then
      if s.length > 6 then
        let others ← (rows.eraseIdx i).mapM fun other => do
          let .str t ← keyOf other "slice" | throw "ot.key.slice is not a function"
          pure t
        id := .str (short s others)
    out := out.push (obj.set "id" id)
  return out.toList

structure Record where
  key : String
  hint : String

def records (rows : Rows) : Except String (List Record) :=
  rows.mapM fun item => do
    let .str key ← keyOf item "indexOf" | throw "token.key.indexOf is not a function"
    return ⟨key,(item.getD .null).text "token"⟩

def safe (s : String) : Bool :=
  Membership.resource s && s.toList.all (fun c => c.isAlphanum || "-._~".contains c)

structure Target where
  value : String
  secret : Bool
  deriving BEq

def Target.path (target : Target) := endpoint ++ "/token/" ++ target.value

def candidates (tokens : List Record) (id : String) :=
  tokens.filter fun t => t.key.startsWith id

def fallback (tokens : List Record) (id : String) : Bool :=
  tokens.any (fun t => !t.hint.isEmpty && id.startsWith t.hint)

def select (tokens : List Record) (id : String) : Except String Target :=
  match candidates tokens id with
  | [t] => .ok ⟨t.key,false⟩
  | [] =>
    if fallback tokens id then .ok ⟨id,true⟩
    else .error (redact s!"Unknown token id or value \"{id}\".")
  | _ => .error (redact (s!"Token ID \"{id}\" was ambiguous, a new token may have been created " ++
    "since you last ran `npm token list`."))

def resolve (tokens : List Record) (id : String) : Except String Target := do
  let t ← select tokens id
  if id.isEmpty || !safe t.value then throw "Refusing an unsafe token identifier."
  return t

def plan (tokens : List Record) (ids : List String) : Except String (List Target) :=
  ids.mapM (resolve tokens)

/-- No callback is invoked until all requested IDs have been resolved.
    Transport failures can still leave preceding revocations in effect. -/
def revoke {m : Type → Type} [Monad m] (dry offline : Bool) (tokens : List Record)
    (ids : List String) (send : Target → m Unit) : m (Except String (List Target)) := do
  match plan tokens ids with
  | .error e => return .error e
  | .ok targets =>
    if !dry && !offline then targets.forM send
    return .ok targets

end Vnpm.Registry.Token
