import Vnpm.Cache.Index
import Vnpm.Package.Spec
import Vnpm.Data.Collate
import Vnpm.Data.Inspect

namespace Vnpm.Cache.Search

structure Filter where
  name : String
  escaped : String
  range : Option SemVer.Range

def filterFor (req : Package.Spec.Request) : Filter :=
  ⟨req.name.getD "undefined", req.escapedName?.getD "undefined", SemVer.Range.parse req.rawSpec⟩

def patternError (name : String) : Option String := Id.run do
  let pattern := "^" ++ requestKey "" ++ ".*(?<!/[@a-zA-Z]+)/" ++ name ++ "/-/(" ++ name ++ "[^/]+.tgz)$"
  let error := fun reason => some ("Invalid regular expression: /" ++ pattern ++ "/: " ++ reason)
  let mut depth := 0
  let mut atom := false
  for c in name.toList do
    if c == '(' then depth := depth + 1
    if c == ')' then
      if depth == 0 then return error "Unmatched ')'"
      depth := depth - 1
    if c == '*' && !atom then return error "Nothing to repeat"
    atom := c != '(' && c != '*'
  if depth > 0 then return error "Unterminated group"
  return none

private def nameMatch (pattern text : String) : Bool :=
  if !pattern.contains '.' then pattern == text
  else pattern.length == text.length && (pattern.toList.zip text.toList).all
    (fun (p, c) => p == '.' || p == c)

def packument (query : Filter) (key : String) : Bool :=
  key.startsWith (requestKey "") &&
    nameMatch ("/" ++ query.escaped) (key.takeEnd (query.escaped.length + 1)).toString

/-- The direct filename fallback in cache.js excludes an alphabetic path prefix
    before the package and uses the unscoped name length to slice the filename. -/
def archive (query : Filter) (key : String) : Bool := Id.run do
  unless key.startsWith (requestKey "") && key.endsWith "tgz" do return false
  let [path, filename] := key.splitOn "/-/" | return false
  let n := query.name.length
  unless nameMatch ("/" ++ query.name) (path.takeEnd (n + 1)).toString do return false
  let base := (path.dropEnd (n + 1)).toString
  let parent := (base.splitOn "/").getLast?.getD ""
  if base.contains '/' && !parent.isEmpty && parent.toList.all (fun c => c == '@' || c.isAlpha) then
    return false
  unless nameMatch query.name (filename.take n).toString && !(filename.drop n).contains '/' do return false
  let short := (query.name.splitOn "/").getLast?.getD ""
  let ver := ((filename.dropEnd 4).drop (short.length + 1)).toString
  return query.range.any (·.satisfies ver)

def declared (query : Filter) (doc : Json) : List String :=
  (doc.get "versions").fields.filterMap fun (version, manifest) => do
    guard (query.range.any (·.satisfies version))
    let target ← (manifest.get "dist").get? "tarball"
    return requestKey (Inspect.asString target)

def matching (query : Filter) (keys : List String) (declaredKeys : List String) : List String :=
  keys.filter fun k => packument query k || archive query k || declaredKeys.contains k

def expandKey (keys : List String) (abbr : String) : Option String :=
  if keys.contains abbr then some abbr
  else if abbr.isEmpty then none
  else match keys.filter (·.startsWith abbr) with
    | [full] => some full
    | _ => none

def expandKeys (keys requested : List String) : Except String (List String) := do
  if requested.isEmpty then return keys
  let mut chosen := []
  for key in requested do
    let some full := expandKey keys key | throw ("Invalid npx key " ++ key)
    if !chosen.contains full then chosen := full :: chosen
  return (Json.object (chosen.reverse.map (·, Json.null))).fields.map Prod.fst

end Vnpm.Cache.Search
