import Vnpm.Package.Spec
import Vnpm.Data.Nfkd
import Lean.Data.Json

namespace Tests.SpecProbe

open Vnpm.Package Vnpm.Package.Spec

-- Fixed-size blocks keep the scalar comparison input small. The third
-- string records the number of output scalars for each input character.
def lowerBlock (start : String) : Lean.Json := Id.run do
  let some first := start.toNat? | return .null
  let mut mapped := ""
  let mut context := ""
  let mut widths := ""
  for n in [first:first+4096] do
    if n ≥ 0x110000 || (0xd800 ≤ n && n < 0xe000) then continue
    let c := Char.ofNat n
    let lower := Vnpm.JS.lower (String.singleton c)
    mapped := mapped ++ lower
    widths := widths.push (Char.ofNat (48 + lower.length))
    context := context.push (match Vnpm.JS.Lower.classify c with
      | .other => '0' | .cased => '1' | .skip => '2')
  return .arr #[.str mapped,.str context,.str widths]

def nfkdBlock (start : String) : Lean.Json := Id.run do
  let some first := start.toNat? | return .null
  let mut normalized := ""
  let mut keys := ""
  let mut widths := ""
  for n in [first:first+4096] do
    if n ≥ 0x110000 || (0xd800 ≤ n && n < 0xe000) then continue
    let s := String.singleton (Char.ofNat n)
    let form := Vnpm.JS.Nfkd.normalize s
    let key := Vnpm.JS.Nfkd.mapKey s
    normalized := normalized ++ form
    keys := keys ++ key
    widths := (widths.push (Char.ofNat (48 + form.length))).push (Char.ofNat (48 + key.length))
  return .arr #[.str normalized,.str keys,.str widths]

def nfkdText (s : String) : Lean.Json :=
  .arr #[.str (Vnpm.JS.Nfkd.normalize s), .str (Vnpm.JS.Nfkd.mapKey s)]

def name (text : String) : Lean.Json :=
  .arr #[Lean.toJson (Name.validOld text), Lean.toJson (Name.validNew text),
    Lean.toJson (Name.errors text), Lean.toJson (Name.warnings text)]

def either (x : Except Error String) : Lean.Json :=
  match x with
  | .ok text => Lean.toJson ["ok", text]
  | .error err => Lean.toJson ["error", err.code, err.message]

def requestFields (req : Request) : Lean.Json :=
  Lean.toJson [some req.raw, req.name, req.scope?, req.escapedName?, some req.rawSpec]

def requestFrom (text : String) : Except Error Request :=
  match text.splitOn "\x00" with
  | [arg] => parseRequest arg
  | [name, spec] => request (some name) spec
  | _ => .error ⟨"", "invalid fixture"⟩

def registrySpec (text : String) : Lean.Json := Id.run do
  let req ← match requestFrom text with
    | .error err => return either (.error err)
    | .ok req => pure req
  let kind ← match registry req with
    | .error err => return either (.error err)
    | .ok kind => pure kind.type
  let fetch := Vnpm.SemVer.trim req.rawSpec
  return .arr #[.str kind, requestFields req, .str fetch, .str (req.asString none (some fetch)),
    either (purl req kind defaultRegistry), either (purl req kind "https://packages.example.test")]

def optional (key : String) (value : Option String) : List (String × Lean.Json) :=
  value.toList.map fun s => (key, .str s)

def fields (r : Result) : List (String × Lean.Json) := Id.run do
  let req := r.request
  let mut result := [("type", .str r.type), ("raw", .str req.raw), ("rawSpec", .str req.rawSpec),
    ("saveSpec", Lean.toJson r.save?), ("fetchSpec", Lean.toJson r.fetch?)]
  result := result ++ optional "name" req.name ++ optional "escapedName" req.escapedName? ++
    optional "scope" req.scope?
  if r.registry then result := ("registry", .bool true) :: result
  match r.source with
  | .path path => return ("where", .str path.base) :: result
  | .git repo =>
    let attrs := repo.attrs
    let commit := if attrs.noFragment then [("gitCommittish", Lean.Json.null)]
      else optional "gitCommittish" attrs.commit
    return result ++ commit ++ optional "gitRange" attrs.range ++ optional "gitSubdir" attrs.subdir
  | _ => return result

def full (text : String) : Lean.Json := Id.run do
  let base :: home :: parts := text.splitOn "\x00" | return .null
  let out := (requestFrom (String.intercalate "\x00" parts)).bind (resolveRequest ⟨base, home⟩)
  match out with
  | .error err => return either (.error err)
  | .ok r =>
    let extra := match r.source with
      | .alias req c => [("subSpec", Lean.Json.mkObj (fields ⟨req, .registry c⟩))]
      | _ => []
    let warnings := match r.source with
      | .git repo => repo.attrs.warnings
      | _ => []
    return .arr #[.str r.format, .mkObj (fields r ++ extra), Lean.toJson warnings]

end Tests.SpecProbe
