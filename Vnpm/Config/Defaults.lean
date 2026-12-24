import Vnpm.Config.DefaultData
import Vnpm.Config.Input
import Vnpm.Config.CI
import Vnpm.CLI.Result

namespace Vnpm.Config

def envFirst (env : Environment) (keys : List String) (fallback := "") : String :=
  ((keys.filterMap (fun key => env.lookup key)).find? (!·.isEmpty)).getD fallback

def cacheDefault (env : Environment) (windows : Bool) : String :=
  if windows then envFirst env ["LOCALAPPDATA"] "~" ++ "/npm-cache" else "~/.npm"

def viewerDefault (windows : Bool) : String := if windows then "browser" else "man"

/-- Raw environment-sensitive defaults shared by the POSIX CLI and
    the library's platform-specific descriptor catalogue. -/
def environmentDefault (env : Environment) (windows : Bool) (key : String) : Option Value :=
  match key with
  | "editor" =>
    let fallback := if windows then (env.lookup "SYSTEMROOT").getD "undefined" ++ "\\notepad.exe" else "vi"
    some (.text (envFirst env ["EDITOR", "VISUAL"] fallback))
  | "shell" =>
    let cmd := if windows then envFirst env ["ComSpec"] "cmd" else envFirst env ["SHELL"] "sh"
    some (.text cmd)
  | "color" => some (.flag (["", "0"].contains (envFirst env ["NO_COLOR"])))
  | "unicode" =>
    let locale := (envFirst env ["LC_ALL", "LC_CTYPE", "LANG"]).toLower
    some (.flag (locale.endsWith "utf-8" || locale.endsWith "utf8"))
  | "omit" => some (if env.lookup "NODE_ENV" == some "production" then .text "dev" else .emptyList)
  | _ => none

def initial (ctx : Context) (progress : Bool) (key : String) (raw : Value) : Value :=
  match key with
  | "progress" => .flag progress
  | "viewer" => .text (viewerDefault System.Platform.isWindows)
  | "cache" => field ctx key (.text (cacheDefault ctx.env System.Platform.isWindows))
  | "prefix" => .text ctx.defaultPrefix
  | "globalconfig" | "global-ignore-file" => .null
  | "node-gyp" => .text (Path.systemAbsolute ctx.appRoot raw.render)
  | _ => field ctx key ((environmentDefault ctx.env System.Platform.isWindows key).getD raw)

def defaults (ctx : Context) (toolVersion := CLI.npmVersion) (streams : OutputStreams := {}) : Layer :=
  let progress := streams.progressDefault (CI.detect ctx.env)
  let entries := defaultEntries.map fun (key, value) => (key, initial ctx progress key value)
  { bindings := ("npm-version", .text toolVersion) :: entries.reverse }

def Layer.replace (layer : Layer) (key : String) (value : Value) : Layer :=
  { layer with bindings := layer.bindings.map fun (k, v) => (k, if key == k then value else v) }

/-- An inherited setter stops being a getter after any first assignment,
    even one that stores exactly the original null placeholder. -/
def Layer.unassigned (base : Layer) (key : String) : Bool :=
  base.bindings.lookup key == some .null && !base.fixedPaths.contains key

def assignPath (base layer : Layer) (key : String) : Layer × Layer :=
  match layer.bindings.lookup key with
  | some value =>
    if base.unassigned key then
      ({base.replace key value with fixedPaths := key :: base.fixedPaths},
       {layer with bindings := layer.bindings.filter (·.1 != key)})
    else (base, layer)
  | none => (base, layer)

/-- Replace the value at the first remaining write, retaining its position. -/
def lastPath (key : String) (value : Value) : Bindings → Bindings
  | [] => []
  | (name,v) :: rest =>
    if name == key then (key,value) :: rest.filter (·.1 != key)
    else (name,v) :: lastPath key value rest

def assignPaths (base layer : Layer) (key : String) : Layer × Layer :=
  match layer.bindings.filter (·.1 == key) with
  | (_,last) :: second :: rest =>
    let ordered := layer.bindings.reverse
    let first := (rest.getLast?.getD second).2
    let fixed := (assignPath base {bindings := [(key,first)]} key).1
    let own := if base.unassigned key then ordered.eraseP (·.1 == key) else ordered
    (fixed, {layer with bindings := (lastPath key last own).reverse})
  | _ => assignPath base layer key

def loadLayer (cfg : Layers) (src : Source) (layer : Layer) : Layers :=
  let (base, rest) := dynamicPaths.foldl (fun (b,l) k => assignPaths b l k)
    (cfg.atSource .defaults, layer)
  (cfg.set .defaults base).set src rest

def prefixFile (cfg : Layers) (name : String) : Except SetupIssue String :=
  match (cfg.get "prefix").getD .undefined with
  | .text dir => .ok (Path.systemAbsolute dir name)
  | value => .error (.pathType "paths[0]" value)

/-- Export enumerates default values as well as the effective keys. -/
def dynamicFailure (cfg : Layers) : Option SetupIssue := do
  guard (dynamicPaths.any (cfg.atSource .defaults).unassigned)
  let .error why := prefixFile cfg "etc/npmrc" | none
  return why

def resolvePaths (cfg : Layers) : Layers := Id.run do
  let mut base := cfg.atSource .defaults
  for key in dynamicPaths do
    if base.unassigned key then
      let name := if key == "globalconfig" then "etc/npmrc" else "etc/npmignore"
      if let .ok path := prefixFile cfg name then base := base.replace key (.text path)
  return cfg.set .defaults base

/-- The npm loader normalizes the winning source after exporting child
    environment variables. JS treats even an empty array as truthy. -/
def canonicalScope? (value : Value) : Option String := do
  guard (value.truthy && !value.noPrimitive && !value.render.startsWith "@")
  return "@" ++ value.render

def scopeFile (src : Source) : Bool := [.global, .user, .project].contains src

def Layer.withScope (layer : Layer) (src : Source) (scope : String) : Layer :=
  let updated := layer.replace "scope" (.text scope)
  if scopeFile src then {updated with pendingScope := some scope} else updated

def normalizeScope (cfg : Layers) : Layers :=
  match cfg.find "scope" with
  | some (src, value) =>
    match canonicalScope? value with
    | some scope => cfg.set src ((cfg.atSource src).withScope src scope)
    | none => cfg
  | none => cfg

/-- The disk snapshot remains authoritative for the concurrent-write check.
    A pending normalization only affects the document used for a later save. -/
def Layer.document (layer : Layer) : Ini.Document :=
  let doc := Ini.decode (layer.raw.getD "")
  match layer.pendingScope with
  | none => doc
  | some scope => { doc with entries := Json.put "scope" (.str scope) doc.entries }

end Vnpm.Config
