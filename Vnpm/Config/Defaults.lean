import Vnpm.Config.DefaultData
import Vnpm.Config.Input
import Vnpm.CLI.Result

namespace Vnpm.Config

def dynamicPaths := ["globalconfig", "global-ignore-file"]

private def envFirst (ctx : Context) (keys : List String) (fallback := "") : String :=
  ((keys.filterMap (fun key => ctx.env.lookup key)).find? (!·.isEmpty)).getD fallback

private def initial (ctx : Context) (key : String) (raw : Value) : Value :=
  match key with
  | "prefix" => .text ctx.defaultPrefix
  | "globalconfig" | "global-ignore-file" => .null
  | "node-gyp" => .text (Path.absolute ctx.appRoot raw.render)
  | "editor" => .text (envFirst ctx ["EDITOR", "VISUAL"] "vi")
  | "shell" => .text (envFirst ctx ["SHELL"] "sh")
  | "color" => .flag (["", "0"].contains (envFirst ctx ["NO_COLOR"]))
  | "unicode" =>
    let locale := (envFirst ctx ["LC_ALL", "LC_CTYPE", "LANG"]).toLower
    .flag (locale.endsWith "utf-8" || locale.endsWith "utf8")
  | "omit" => if ctx.env.lookup "NODE_ENV" == some "production" then .text "dev" else .emptyList
  | _ => field ctx key raw

def defaults (ctx : Context) (toolVersion := CLI.npmVersion) : Layer :=
  let entries := defaultEntries.map fun (key, value) => (key, initial ctx key value)
  { bindings := ("npm-version", .text toolVersion) :: entries.reverse }

def Layer.replace (layer : Layer) (key : String) (value : Value) : Layer :=
  { layer with bindings := layer.bindings.map fun (k, v) => (k, if key == k then value else v) }

/-- npm defines two inherited setters on the default object. Assigning either key
    first updates that object, then subsequent assignments shadow it normally. -/
def loadLayer (cfg : Layers) (src : Source) (layer : Layer) : Layers := Id.run do
  let mut layer := layer
  let mut base := cfg.atSource .defaults
  for key in dynamicPaths do
    if let some value := layer.bindings.lookup key then
      if base.bindings.lookup key == some .null then
        base := base.replace key value
        layer := { layer with bindings := layer.bindings.filter (·.1 != key) }
  return (cfg.set .defaults base).set src layer

def resolvePaths (cfg : Layers) : Layers := Id.run do
  let mut base := cfg.atSource .defaults
  for key in dynamicPaths do
    if base.bindings.lookup key == some .null then
      let name := if key == "globalconfig" then "etc/npmrc" else "etc/npmignore"
      base := base.replace key (.text (Path.absolute (cfg.string "prefix") name))
  return cfg.set .defaults base

def normalizeScope (cfg : Layers) : Layers := Id.run do
  let some (src, .text scope) := cfg.find "scope" | return cfg
  if scope.isEmpty || scope.startsWith "@" then return cfg
  return cfg.set src ((cfg.atSource src).replace "scope" (.text ("@" ++ scope)))

end Vnpm.Config
