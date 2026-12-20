import Vnpm.Package.Init.Metadata

namespace Vnpm.Package.PublishManifest

open Update

/-- Changes from package-json.fix are reported on the final read only.
    They do not imply any write to the source manifest. -/
def binChanges (pkg : Json) : List String := Id.run do
  if !truthy (pkg.get "bin") then return []
  let mut acc := #[]
  match pkg.get "bin" with
  | .arr _ => acc := acc.push "\"bin\" was converted to an object"
  | .str _ =>
    if (pkg.text "name").isEmpty then return []
    acc := acc.push "\"bin\" was converted to an object"
  | .obj _ => pure ()
  | _ => return []
  for (key,v) in (Json.object (binFields pkg)).fields do
    let base := ((Config.Path.components (unixPath key)).getLast?).getD ""
    let target := unixPath (v.string?.getD "")
    if base.isEmpty || target.isEmpty then
      acc := acc.push ("removed invalid \"bin[" ++ key ++ "]\"")
      continue
    if base != key then acc := acc.push (s!"\"bin[{key}]\" was renamed to \"bin[{base}]\"")
    if base != key || target != v.string?.getD "" then
      acc := acc.push (s!"\"bin[{base}]\" script name {target} was invalid and removed")
  if (bins pkg).isEmpty then acc := acc.push "empty \"bin\" was removed"
  return acc.toList

def bundleChanges (pkg : Json) : List String :=
  match pkg.get? "bundleDependencies" with
  | some (.bool false) => ["\"bundleDependencies\" was changed from \"false\" to \"[]\""]
  | some (.bool true) => ["\"bundleDependencies\" was auto-populated from \"dependencies\""]
  | some (.obj _) => ["\"bundleDependencies\" was changed from an object to an array"]
  | none | some (.arr _) => []
  | _ => ["\"bundleDependencies\" was removed"]

def scriptChanges (pkg : Json) : List String :=
  match pkg.get? "scripts" with
  | none | some .null => []
  | some (.obj _) | some (.arr _) =>
    (entries (pkg.get "scripts")).filterMap fun (k,v) =>
      match v with
      | .str s => if Fix.script s == s then none
        else some (s!"scripts entry \"{k}\" was fixed to remove node_modules/.bin reference")
      | _ => some (s!"Invalid scripts.\"{k}\" was removed")
  | _ => ["Removed invalid \"scripts\""]

def repoChanges (pkg : Json) : List String := Id.run do
  let mut old := pkg.get "repository"
  let mut acc := #[]
  if truthy (pkg.get "repositories") then
    acc := acc.push ("\"repository\" was set to the first entry in \"repositories\" (" ++
      Inspect.asString (pkg.get "repository" (.str "undefined")) ++ ")")
    old := (Query.property? (pkg.get "repositories") "0").getD .null
  if !truthy old then return acc.toList
  if old.string?.isSome then acc := acc.push "\"repository\" was changed from a string to an object"
  let raw := old.string?.getD (old.text "url")
  let fixed := (Fix.repository pkg).getD .null |>.text "url"
  if raw != fixed then acc := acc.push ("\"repository.url\" was normalized to \"" ++ fixed ++ "\"")
  return acc.toList

def depChanges (pkg : Json) : List String := Id.run do
  let mut acc := #[]
  for key in ["dependencies","devDependencies","optionalDependencies"] do
    let val := pkg.get key
    if !truthy val then continue
    match val with
    | .arr _ => acc := acc.push (s!"\"{key}\" was converted from an array into an object")
    | .str _ => acc := acc.push (s!"\"{key}\" was converted from a string into an object")
    | _ => pure ()
  for key in ["dependencies","devDependencies"] do
    let some raw := pkg.get? key | continue
    let some deps := Fix.dependencies? true raw | continue
    let .obj fields := deps | do
      acc := acc.push (s!"Removed invalid \"{key}\"")
      continue
    for (name,v) in fields do
      if let .str s := v then
        if Hosted.normalize s != s then acc := acc.push (s!"Normalized git reference to \"{key}.{name}\"")
      else acc := acc.push (s!"Removed invalid \"{key}.{name}\"")
  return acc.toList

def corrections (pkg : Json) (name version : String) : List String :=
  let named := if !truthy (pkg.get "name") then ["Missing \"name\" field was set to an empty string"]
    else if name != pkg.text "name" then ["Whitespace was trimmed from \"name\""] else []
  let numbered := if version != pkg.text "version" then ["\"version\" was cleaned and set to \"" ++ version ++ "\""] else []
  binChanges pkg ++ named ++ numbered ++ bundleChanges pkg ++ scriptChanges pkg ++ repoChanges pkg ++ depChanges pkg

structure Facts where
  files : List String := []
  authors : Option String := none
  readme : Option (String × String) := none
  manuals : List String := []
  bin : Option Json := none
  gitHead : Option String := none
  declarations : Bool := false

def contributors (raw : String) : Json :=
  .arr (((raw.splitOn "\n").map SemVer.trim).filterMap fun line =>
    if line.isEmpty || line.startsWith "#" then none else some (.str line))

def noReadme := "ERROR: No README data found!"

def readme (pkg : Json) (source : Option (String × String)) : Json :=
  if truthy (pkg.get "readme") then pkg else
    match source with
    | none => pkg.set "readme" (.str noReadme)
    | some (name,text) =>
      (pkg.set "readme" (.str (if text.isEmpty then noReadme else text))).set "readmeFilename" (.str name)

def manuals (pkg : Json) (paths : List String) : Json :=
  let values := if truthy (pkg.get "man") then
      match pkg.get "man" with
      | .arr items => items
      | other => [other]
    else paths.map Json.str
  let valid := values.filterMap (fun v => v.string?.map (Json.str ∘ unixPath))
  if valid.isEmpty then pkg.erase "man" else pkg.set "man" (.arr valid)

def main (pkg : Json) : Except String String :=
  let v := pkg.get "main"
  if !truthy v then .ok "index.js"
  else match v with
    | .str s => .ok s
    | _ => .error "The \"main\" attribute must be of type string."

def addTypes (pkg : Json) (entry : String) (found : Bool) :=
  if found && (pkg.get? "types").isNone && (pkg.get? "typings").isNone then
    pkg.set "types" (.str (Init.declarations entry))
  else pkg

def discover (pkg : Json) (facts : Facts) : Except String Json := do
  let mut out := Init.gyp facts.files pkg
  if let some data := facts.authors then
    if !truthy (pkg.get "contributors") then out := out.set "contributors" (contributors data)
  out := manuals (readme out facts.readme) facts.manuals
  if let some bins := facts.bin then out := out.set "bin" bins else out := Fix.fixBin out
  if let some head := facts.gitHead then
    if !truthy (pkg.get "gitHead") then out := out.set "gitHead" (.str head)
  let entry ← main pkg
  return addTypes out entry facts.declarations

def finish (data : Json) : Except String Json := do
  let named := Normalize.attributes data
  let mut out := Normalize.bundled named
  if (named.get? "bundleDependencies").isNone && named.get "bundledDependencies" == .bool false then
    out := out.erase "bundleDependencies"
  if (out.get "overrides").fields.isEmpty then out := out.erase "overrides"
  out := Fix.normalize out (out.text "name") (out.text "version")
  if (out.get "readme").string?.isNone && !truthy (out.get "description") then
    throw "description.trim is not a function"
  for k in ["maintainers","contributors"] do
    if (out.get k).items.contains .null then throw "Cannot read properties of null (reading 'name')"
  let final := Init.metadata out (out.text "readme")
  if truthy (out.get "author") then return final.set "author" (Init.parsePerson (out.get "author"))
  return final

end Vnpm.Package.PublishManifest
