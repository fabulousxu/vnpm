import Vnpm.Cache.Search
import Vnpm.Runtime.Cache
import Vnpm.Runtime.Trees
import Vnpm.Runtime.PackageFacts

namespace Vnpm.CacheCommand

open CLI Config Vnpm.Runtime Cache Search System

def cachePath (cfg : Layers) := FilePath.mk (cfg.string "cache") / "_cacache"

def context (loaded : Loaded) : Package.Spec.Context :=
  ⟨loaded.ctx.cwd, loaded.ctx.home⟩

def listing (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let root := cachePath cfg
  let entries ← DiskCache.entries root
  let keys := entries.toList.map Prod.fst
  let mut selected := if args.isEmpty then keys else []
  for arg in args do
    let parsed ← match Package.Spec.parse (context loaded) arg with
      | .ok value => pure value
      | .error e => return commandError cfg e.code e.message
    if parsed.type == "tag" && !parsed.request.rawSpec.isEmpty then
      return usageError cfg doc "" "Cannot list cache keys for a tagged package."
    let q := filterFor parsed.request
    if let some err := patternError q.name then return commandError cfg "" err
    let mut downloads := []
    for key in keys.filter (packument q) do
      let some entry := entries[key]? | continue
      let .ok data ← DiskCache.read root entry.integrity | continue
      let some text := String.fromUTF8? data.data | continue
      let .ok manifest := Json.parseFile text | continue
      downloads := declared q manifest ++ downloads
    selected := (matching q keys downloads ++ selected).eraseDups
  return {stdout := String.join ((Collate.sortBy selected id).map (· ++ "\n"))}

def npxPackages (ctx : Package.Spec.Context) (color : Bool) (tree : Graph.Tree) (pkg : Json) :
    Option (List String) := do
  let cyan := paint color "36" "39"
  let blue := paint color "34" "39"
  let child := fun name => tree.node? (Graph.Location.dependency "" name)
  let mut lines := []
  if Package.Update.truthy (pkg.get "_npx") then
    let .arr specs := (pkg.get "_npx").get "packages" | none
    for spec in specs do
      let raw ← spec.string?
      let parsed ← (Package.Spec.parse ctx raw).toOption
      let label := "- " ++ cyan raw
      if parsed.type == "directory" then
        lines := label :: lines
      else
        let node ← child (← parsed.request.name)
        lines := (label ++ " (" ++ blue node.pkgid ++ ")") :: lines
    return "packages:" :: lines.reverse
  for (dep, _) in (pkg.get "dependencies").fields do
    let node ← child dep
    lines := ("- " ++ cyan (if node.isLink then node.realpath else node.pkgid)) :: lines
  return "packages: (unknown)" :: "dependencies:" :: lines.reverse

def npxInfo (loaded : Loaded) (path : FilePath) (key : String) (pkg : Option Json) : IO String := do
  let color := loaded.config.string "color" == "always"
  let blue := paint color "34" "39"
  let mut details := none
  if let some pkg := pkg then
    if let .ok tree ← loadVirtual {root := path.toString, home := loaded.ctx.home} then
      details := npxPackages (context loaded) color tree pkg
  let label := if details.isSome then paint color "32" "39" "valid" else paint color "31" "39" "invalid"
  let lines := [label ++ " npx cache entry with key " ++ blue key, "location: " ++ blue path.toString]
  return String.intercalate "\n" (lines ++ details.getD []) ++ "\n\n"

def npx (loaded : Loaded) (doc : CommandDoc) (action : String) (requested : List String) : IO Result := do
  let cfg := loaded.config
  if action == "info" && requested.isEmpty then return usageError cfg doc
  let root := FilePath.mk (cfg.string "cache") / "_npx"
  unless ← DiskCache.directory root [] do return .output "npx cache does not exist"
  let names ← listNames root
  let keys := (Json.object (names.map (·, Json.null))).fields.map Prod.fst
  let wanted := if action == "ls" then [] else requested
  let selected ← match expandKeys keys wanted with
    | .ok ks => pure ks
    | .error msg => return usageError cfg doc "" msg
  let mut out := ""
  for key in selected do
    let path := root / key
    let pkg ← if (← DiskCache.type? path) == some .dir then do
        let _ ← DiskCache.type? (path / "package.json")
        pure ((← readDocument cfg path.toString).toOption.map (·.content))
      else pure none
    if action == "ls" then
      let text := match pkg with
        | none => "(empty/invalid)"
        | some p =>
          if Package.Update.truthy (p.get "_npx") then
            String.intercalate ", " (((p.get "_npx").get "packages").items.map Inspect.asString)
          else "(unknown)"
      out := out ++ key ++ ": " ++ text ++ "\n"
    else out := out ++ (← npxInfo loaded path key pkg)
  return {stdout := out}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  match args with
  | "ls" :: rest => listing loaded doc rest
  | "npx" :: ("ls" :: keys) => npx loaded doc "ls" keys
  | "npx" :: ("info" :: keys) => npx loaded doc "info" keys
  | ["add"] => return usageError loaded.config doc "" "First argument to `add` is required"
  | _ => return usageError loaded.config doc

end Vnpm.CacheCommand
