import Vnpm.Config.Defaults
import Vnpm.Config.Display

namespace Vnpm.Config

namespace Environment

def set (env : Environment) (name value : String) : Environment :=
  (name, value) :: env.filter (·.1 != name)

def overlay (env updates : Environment) : Environment :=
  updates.foldl (fun e (k, v) => e.set k v) env

end Environment

namespace Export

def publicKey (key : String) : Bool :=
  !key.startsWith "/" && !key.startsWith "@" && !key.startsWith "_"

def eligible (key : String) : Bool :=
  publicKey key && !(deprecated.lookup key).isSome && !noEnvExport.contains key

def envName (key : String) : String := "npm_config_" ++ (key.replace "-" "_").toLower

def encodeItem (v : Json) : String :=
  match v with
  | .arr xs => String.intercalate "\n\n" (xs.map encodeItem)
  | .null | .bool false | .obj _ => ""
  | other => Inspect.asString other
termination_by sizeOf v
decreasing_by decreasing_tactic

def encode : Value → String
  | .sequence xs => encodeItem (.arr (Value.jsonItems xs))
  | .indexed xs => encodeItem (.arr (Value.jsonItems (xs.map ArrayItem.slot)))
  | .null | .undefined | .flag false | .record .. => ""
  | value => value.render

def encodeList (values : List Value) : String := String.intercalate "\n\n" (values.map encode)

/-- The reference compares against definition defaults, before path expansion
    and the local prefix setters. A string default for a list-valued option
    also differs from the array produced by parsing it. -/
private def isDefault (cfg : Layers) (key : String) (values : List Value) : Bool :=
  if (defaultEntries.lookup key).isNone && values == [.undefined] then true
  else if key == "noproxy" then false
  else if ["cache", "globalconfig", "global-ignore-file", "init-module", "prefix", "userconfig"].contains key
    then defaultEntries.lookup key == values.head?
  else
    let layer := cfg.atSource .defaults
    let raw := layer.bindings.filterMap fun (k, v) =>
      if k == key && v != .emptyList then some v else none
    raw.reverse == values && (layer.bindings.lookup key).isSome

def entry? (cfg : Layers) (key : String) : Option (String × String) := do
  guard (eligible key)
  let (source, value) ← cfg.find key
  -- A non-null before is a JS Date, and setEnvs excludes object values.
  guard (key != "before" || value == .null)
  guard (!(value matches .record ..))
  let values := cfg.values key
  let changed := if isDefault cfg key values then
      source == .cli && (cfg.set .cli {}).values key != values
    else source != .env
  guard changed
  return (envName key, encodeList values)

def variables (cfg : Layers) : Environment :=
  let keys := (priority.flatMap (fun source => (cfg.atSource source).keys)).eraseDups
  keys.filterMap (entry? cfg)

/-- Return the environment at the end of config.load(). npmBin is supplied
    by the launcher so children call the same implementation as the parent. -/
def apply (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin : String) : Environment := Id.run do
  let mut env := ctx.env.overlay (variables cfg)
  for (key, name) in [("editor", "EDITOR"), ("node-options", "NODE_OPTIONS")] do
    let value := cfg.string key
    if !value.isEmpty then env := env.set name value
  let npm := cfg.string "npm-version"
  return env.overlay [
    ("INIT_CWD", ctx.cwd), ("HOME", ctx.home), ("npm_config_global_prefix", paths.globalPrefix),
    ("npm_config_local_prefix", paths.localPrefix), ("npm_config_node_gyp", cfg.string "node-gyp"),
    ("npm_config_npm_version", if npm.isEmpty then "unknown" else npm), ("npm_execpath", npmBin),
    ("npm_node_execpath", ctx.nodeExe), ("NODE", ctx.nodeExe)]

end Export

end Vnpm.Config
