import Vnpm.Config.Export
import Vnpm.Config.OrderedEnv
import Vnpm.Config.WorkspaceSelection
import Vnpm.Config.Agent
import Vnpm.Data.Inspect

namespace Vnpm.Lifecycle

open Config

structure Platform where
  node : String
  os : String
  arch : String
  deriving BEq, Repr

def userAgent (cfg : Layers) (platform : Platform) (ci := "") : String :=
  Agent.render (cfg.string "user-agent") (Agent.variables ("v" ++ platform.node)
    (Agent.npmVersion cfg) platform.os platform.arch (Workspaces.requested cfg) ci)

def commandAssignments (cfg : Layers) (command : String) (platform : Platform) (ci := "") :
    Environment :=
  let production := if cfg.productionEnv || (cfg.values "omit").contains (.text "dev") then
      [("NODE_ENV","production")] else []
  [("npm_config_user_agent", userAgent cfg platform ci)] ++ production ++
    [("COLOR", if cfg.stdoutColor then "1" else "0"), ("npm_command", command)]

def commandEnv (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (npmBin command : String) (platform : Platform) (ci := "") : Environment :=
  Environment.ordered (Export.apply ctx snapshot paths npmBin)
    (commandAssignments cfg command platform ci)

/-- Flatten only the fields selected by @npmcli/run-script's package-envs.js. -/
def flatten (name : String) (value : Json) : Environment :=
  match value with
  | .null | .bool false => [(name, "")]
  | .obj pairs => pairs.flatMap fun p => flatten (name ++ "_" ++ p.1) p.2
  | .arr xs => xs.attach.zipIdx.flatMap fun (x, i) => flatten (name ++ "_" ++ toString i) x.val
  | v => [(name, Inspect.asString v)]
termination_by sizeOf value
decreasing_by
  · rename_i hp
    have h := List.sizeOf_lt_of_mem hp
    cases p
    simp_all
    omega
  · have h := List.sizeOf_lt_of_mem x.property
    simp
    omega

def packageKeys := ["name", "version", "config", "engines", "bin"]

def packageEnv (pkg : Json) : Environment :=
  packageKeys.flatMap fun key =>
    match pkg.get? key with
    | some value => flatten ("npm_package_" ++ key) value
    | none => []

def binDirectories (dir : String) : List String :=
  (Path.ancestors dir).map fun path => Path.absolute path "node_modules/.bin"

/-- Avoid allocating a lower-case copy of every package variable twice. -/
def pathKey (key : String) : Bool :=
  key.length == 4 && key.toLower == "path"

def prependPath (env : Environment) (paths : List String) : Environment :=
  let legacy := env.foldl (fun prev (key, value) =>
    if !pathKey key || value.isEmpty then prev
    else prev ++ (value.splitOn ":").filter (!prev.contains ·)) []
  let replacement := String.intercalate ":" (paths ++ [String.intercalate ":" legacy])
  env.map fun (k, v) => (k, if pathKey k then replacement else v)

structure Invocation where
  dir : String
  pkg : Json
  event : String
  script : String
  args : List String := []
  extra : Environment := []
  bins : List String := []
  deriving BEq, Repr

def Invocation.assignments (inv : Invocation) (root : String) : Environment :=
  inv.extra ++ packageEnv inv.pkg ++
    [("npm_package_json", Path.absolute inv.dir "package.json"),
     ("npm_lifecycle_event", inv.event), ("npm_lifecycle_script", inv.script),
     ("npm_config_node_gyp", Path.absolute root "node_modules/node-gyp/bin/node-gyp.js")]

def Invocation.withPaths (inv : Invocation) (root : String) (base : Environment)
    (dirs : List String) : Environment :=
  let env := Environment.ordered base (inv.assignments root)
  let shim := Path.absolute root "node_modules/@npmcli/run-script/lib/node-gyp-bin"
  prependPath env (inv.bins ++ dirs ++ [shim])

def Invocation.env (inv : Invocation) (root : String) (base : Environment) : Environment :=
  inv.withPaths root base (binDirectories inv.dir)

end Vnpm.Lifecycle
