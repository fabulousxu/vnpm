import Vnpm.Data.Object
import Vnpm.Data.Form
import Vnpm.Data.Pattern
import Vnpm.Registry.ReleaseTime
import Vnpm.Runtime.Stamp
import Vnpm.Package.Update
import Vnpm.Config.Layers

namespace Vnpm.Registry.Search

open Config Package.Update

def terms (args : List String) : List String := (args.map String.toLower).filter (!·.isEmpty)

/-- CLI form fields and library query slots share the score policy.
    An explicit sort mode overrides all three caller-provided weights. -/
def scoring {α : Type} (sort : String) (number : Decimal → α)
    (custom : String → Decimal → α) : List (String × α) :=
  let (q,p,m) := match sort with
    | "quality" => (number 1,number 0,number 0)
    | "popularity" => (number 0,number 1,number 0)
    | "maintenance" => (number 0,number 0,number 1)
    | "optimal" => (number ⟨65,2⟩, number ⟨98,2⟩, number ⟨5,1⟩)
    | _ => (custom "quality" ⟨65,2⟩, custom "popularity" ⟨98,2⟩, custom "maintenance" ⟨5,1⟩)
  [("quality",q),("popularity",p),("maintenance",m)]

def weights (fields : List (String × String)) : List (String × String) :=
  scoring (Form.get fields "sortBy" "") Decimal.render fun name d => Form.get fields name d.render

def endpoint (cfg : Layers) (args : List String) : String :=
  let options := Form.parse (cfg.string "searchopts")
  let params := [("text", String.intercalate " " (terms args)), ("size", cfg.string "searchlimit" "20"),
    ("from", Form.get options "from" "0")] ++ weights options
  "/-/v1/search?" ++ Form.query params

def words (pkg : Json) : String :=
  let names := ((pkg.get "maintainers").items.map (·.text "username"))
  let keywords := match pkg.get "keywords" with
    | .str s => [s]
    | .arr xs => xs.filterMap Json.string?
    | _ => []
  let fields := (pkg.text "name" :: names ++ keywords).map (·.trimAscii.toString)
  (String.intercalate " " (fields.filter (!·.isEmpty))).toLower

inductive Exclusion where
  | literal (pattern : String)
  | regex (pattern : Pattern.Expr)
  deriving Repr

def exclusions (input : String) : Except String (List Exclusion) := do
  let raw := input.toLower.splitToList Char.isWhitespace
  let mut out := []
  for s in raw do
    if s.isEmpty then continue
    if s.startsWith "/" then
      let pattern := ((s.drop 1).dropSuffix "/").toString
      out := Exclusion.regex (← Pattern.parse pattern) :: out
    else out := Exclusion.literal s :: out
  return out.reverse

def excluded (text : String) : Exclusion → Bool
  | .literal p => text.contains p
  | .regex pattern => Pattern.test pattern text

def filter (patterns : List Exclusion) (packages : List Json) : List Json :=
  packages.filter (fun pkg => !patterns.any (excluded (words pkg)))

def normalize (pkg : Json) (json : Bool) : Except String Json := do
  let date := pkg.get "date"
  if !truthy date then return pkg
  let stamp := match date with
    | .num n => some n.mantissa
    | .str s => ReleaseTime.millis s
    | _ => none
  let some stamp := stamp |
    if json then return pkg.set "date" .null
    else throw "Invalid time value"
  let iso := Runtime.isoTime (Std.Time.Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt stamp))
  return pkg.set "date" (.str iso)

def select (cfg : Layers) (doc : Json) : Except String (List Json) := do
  let records := entries (doc.get "objects")
  if records.isEmpty then return []
  let detailed := !(Form.get (Form.parse (cfg.string "searchopts")) "detailed" "").isEmpty
  let packages := records.map fun (_, item) => if detailed then item else item.get "package"
  for pkg in packages do
    if (pkg.get? "maintainers").isNone then throw "Cannot read properties of undefined (reading 'map')"
    if !(pkg.get "maintainers" matches .arr _) then throw "data.maintainers.map is not a function"
  let patterns ← exclusions (cfg.string "searchexclude")
  (filter patterns packages).mapM fun pkg => normalize pkg (cfg.flag "json")

end Vnpm.Registry.Search
