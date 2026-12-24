import Vnpm.Config.Defaults
import Vnpm.Config.OrderedEnv
import Vnpm.Data.Lower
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

def envName (key : String) : String := "npm_config_" ++ JS.lower (key.replace "-" "_")

def encodeItem (v : Json) : String :=
  match v with
  | .arr xs => String.intercalate "\n\n" (xs.map encodeItem)
  | .null | .bool false | .obj _ => ""
  | other => Inspect.asString other
termination_by sizeOf v
decreasing_by decreasing_tactic

def encode : Value → String
  | .sequence xs => encodeItem (.arr (Value.jsonItems xs))
  | .indexed xs => encodeItem (.arr (xs.map ArrayItem.stringItem))
  | .null | .undefined | .flag false | .record .. => ""
  | value => value.render

def encodeList (values : List Value) : String := String.intercalate "\n\n" (values.map encode)

/-- Preserve the distinction between a scalar and a one-element array
    until after comparing with the definition or the inherited setting.
    CLI and environment lists use one binding per occurrence. -/
def arrayValue (cfg : Layers) (key : String) : Bool := Id.run do
  let some (source,v) := cfg.find key | return false
  if v.slots?.isSome || v == .emptyList then return true
  if !(kinds.lookup key).any Kind.multiple then return false
  if repeatedList source key then return !(cfg.atSource source).scalarList source key
  return v matches .text _

/-- Raw definition defaults precede path expansion. In particular the
    string default of noproxy is parsed into an array, and omit may be
    initialized as ["dev"] from NODE_ENV. -/
def isDefault (cfg : Layers) (key : String) (values : List Value) : Bool :=
  let defn := defaultEntries.lookup key
  if arrayValue cfg key != (defn == some .emptyList) then false
  -- loadDefaults appends npm-version to the instance but not to the
  -- definition defaults used by set-envs.js.
  else if defn.isNone then values == [.undefined]
  else if ["cache", "globalconfig", "global-ignore-file", "init-module", "prefix", "userconfig"].contains key
    then defn == values.head?
  else
    let layer := cfg.atSource .defaults
    let raw := layer.bindings.filterMap fun (k,v) =>
      if k == key && v != .emptyList then some v else none
    raw.reverse == values && (layer.bindings.lookup key).isSome

def sameSetting (cfg inherited : Layers) (key : String) : Bool :=
  arrayValue cfg key == arrayValue inherited key && cfg.values key == inherited.values key

/-- A parsed scalar date is an object. A file array is still the original
    list at export time, before validation converts its members. -/
def exportable (key : String) : Value → Bool
  | .record .. | .invalidDate _ => false
  | .text _ => key != "before"
  | _ => true

def entry? (cfg : Layers) (key : String) : Option (String × String) := do
  guard (eligible key)
  let (source, value) ← cfg.find key
  guard (exportable key value)
  let values := cfg.values key
  let changed := if isDefault cfg key values then
      source == .cli && !sameSetting cfg (cfg.set .cli {}) key
    else source != .env
  guard changed
  return (envName key, encodeList values)

def variables (cfg : Layers) : Environment :=
  let keys := (priority.flatMap (fun source => (cfg.atSource source).keys)).eraseDups
  keys.filterMap (entry? cfg)

/-- The JS library also accepts a plain object as its environment. These
    direct assignments keep the original values in that object.
    The association list is in lookup order, last assignment first. -/
def direct (cfg : Layers) : Bindings :=
  let optional := [("node-options","NODE_OPTIONS"), ("editor","EDITOR")].filterMap fun (key,name) => do
    let v ← cfg.get key
    guard v.truthy
    return (name,v)
  let npm := (cfg.get "npm-version").getD .undefined
  [("npm_config_npm_version", if npm.truthy then npm else .text "unknown"),
   ("npm_config_node_gyp", (cfg.get "node-gyp").getD (.text ""))] ++ optional

def strings (env : Environment) : Bindings :=
  env.map fun (name,v) => (name,Value.text v)

/-- set-envs.js enumerates the configuration between INIT_CWD and HOME.
    Chained JS assignment writes npm_node_execpath before NODE. -/
def assignments (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin : String) : Bindings :=
  strings ([("INIT_CWD",ctx.cwd)] ++ variables cfg ++
    [("HOME",ctx.home), ("npm_config_global_prefix",paths.globalPrefix),
     ("npm_config_local_prefix",paths.localPrefix)]) ++
    (direct cfg).reverse ++
    strings [("npm_execpath",npmBin), ("npm_node_execpath",ctx.nodeExe), ("NODE",ctx.nodeExe)]

def fields (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin : String) : Bindings :=
  Environment.ordered (strings ctx.env) (assignments ctx cfg paths npmBin)

/-- Process environments convert direct assignments using String(value).
    npmBin is supplied by the launcher so children use the same executable. -/
def apply (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin : String) : Environment :=
  (fields ctx cfg paths npmBin).map fun (name,value) => (name,value.render)

end Export

end Vnpm.Config
