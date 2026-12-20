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

def weights (fields : List (String × String)) : List (String × String) :=
  let (q, p, m) := match Form.get fields "sortBy" "" with
    | "quality" => ("1", "0", "0")
    | "popularity" => ("0", "1", "0")
    | "maintenance" => ("0", "0", "1")
    | "optimal" => ("0.65", "0.98", "0.5")
    | _ => (Form.get fields "quality" "0.65", Form.get fields "popularity" "0.98",
        Form.get fields "maintenance" "0.5")
  [("quality", q), ("popularity", p), ("maintenance", m)]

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
