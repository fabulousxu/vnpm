import Vnpm.Graph.Query.Parser
import Vnpm.Data.Lower
import Vnpm.SemVer.Relations

namespace Vnpm.Graph.Query

open Package.Update SemVer

def flatten (x : Json) : List Json :=
  match x with
  | .arr xs => xs
  | _ => [x]

def follow (objects : List Json) (prop : Option String) : List Json :=
  match prop with
  | none => objects.flatMap flatten
  | some k => objects.flatMap fun o =>
    let v := o.get k
    if truthy v then flatten v else []

def Matcher.objects (m : Matcher) (pkg : Json) : List Json :=
  m.path.foldl follow [pkg]

def Matcher.accepts (m : Matcher) (raw : Json) : Bool := Id.run do
  let value := if truthy raw then raw else Json.str ""
  let some s := (match value with
    | .str s => some s
    | .num n => some (toString n)
    | _ => none) | return false
  let s := if m.insensitive then JS.lower s else s
  let v := if m.insensitive then JS.lower m.value else m.value
  match m.op with
  | "=" => return s == v
  | "~=" => return !v.isEmpty && (s.splitToList (fun c : Char => !c.isAlphanum && c != '_')).contains v
  | "*=" => return s.contains v
  | "|=" => return s.startsWith (v ++ "-")
  | "^=" => return s.startsWith v
  | "$=" => return s.endsWith v
  | _ => return false

def Matcher.matches (m : Matcher) (obj : Json) : Bool :=
  let attr := obj.get m.property
  if m.op.isEmpty then truthy attr
  else match attr with
    | .arr xs => xs.any (fun x => truthy x && m.accepts x)
    | _ => m.accepts attr

def Matcher.test (m : Matcher) (pkg : Json) : Bool :=
  (m.objects pkg).any m.matches

def infer (selector value : Option Version) : String :=
  match selector, value with
  | some _, some _ => "eq"
  | none, none => "intersects"
  | _, _ => "satisfies"

def VersionTest.check (test : VersionTest) (range : Range) (obj : Json) : Except Error Bool := do
  let m := test.matcher
  if !m.op.isEmpty && !m.matches obj then return false
  let .str raw := obj.get m.property | return false
  let some r := Range.parse raw | return false
  let x := SemVer.parse test.expression
  let y := SemVer.parse raw
  let op := if test.op == "infer" then infer x y else test.op
  match op with
  | "intersects" => return r.intersects range
  | "subset" => return r.subset range
  | "gtr" | "ltr" | "satisfies" =>
    let some (v, rng) := (x.map (·, r)) <|> (y.map (·, range)) | return false
    if op == "satisfies" then return rng.test v
    return rng.outside v (op == "gtr")
  | "eq" | "neq" | "gt" | "gte" | "lt" | "lte" =>
    let (some a, some b) := (y, x) | return false
    let c := cmp a b
    return match op with
      | "eq" => c == .eq
      | "neq" => c != .eq
      | "gt" => c == .gt
      | "gte" => c.isGE
      | "lt" => c == .lt
      | _ => c.isLE
  | _ => throw ⟨"EQUERYINVALIDOPERATOR", "`semver." ++ op ++ "` is not a supported operator."⟩

def VersionTest.test (test : VersionTest) (range : Range) (pkg : Json) : Except Error Bool := do
  -- The semver pseudo-class returns from the first named lookup, unlike :attr.
  let objects := match test.matcher.path.find? Option.isSome with
    | some key => follow [pkg] key
    | none => [pkg]
  objects.anyM (test.check range)

end Vnpm.Graph.Query
