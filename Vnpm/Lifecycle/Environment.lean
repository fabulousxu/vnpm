import Vnpm.Config.Export
import Vnpm.Config.WorkspaceSelection
import Vnpm.Data.Inspect

namespace Vnpm.Lifecycle

open Config

structure Platform where
  node : String
  os : String
  arch : String
  deriving BEq, Repr

def userAgent (cfg : Layers) (platform : Platform) (ci := "") : String := Id.run do
  let vars := [
    ("node-version", "v" ++ platform.node), ("npm-version", cfg.string "npm-version"),
    ("platform", platform.os), ("arch", platform.arch),
    ("workspaces", toString (Workspaces.requested cfg)), ("ci", ci)]
  let parts := (cfg.string "user-agent").splitOn "{"
  let mut result := parts.headD ""
  for piece in parts.tail do
    let key := (piece.takeWhile (· != '}')).toString
    let some value := vars.lookup key.toLower |
      result := result ++ "{" ++ piece
      continue
    if key.length == piece.length then result := result ++ "{" ++ piece
    else result := result ++ value ++ (piece.drop (key.length + 1)).toString
  return result.trimAscii.toString

def commandEnv (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (npmBin command : String) (platform : Platform) (ci := "") : Environment :=
  let env := Export.apply ctx snapshot paths npmBin
  let env := if (cfg.values "omit").contains (.text "dev") then env.set "NODE_ENV" "production" else env
  env.overlay [("npm_command", command), ("npm_config_user_agent", userAgent cfg platform ci),
    ("COLOR", if cfg.string "color" == "always" then "1" else "0")]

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

def prependPath (env : Environment) (paths : List String) : Environment :=
  let legacy := env.foldl (fun prev (key, value) =>
    if key.toLower != "path" || value.isEmpty then prev
    else prev ++ (value.splitOn ":").filter (!prev.contains ·)) []
  let replacement := String.intercalate ":" (paths ++ [String.intercalate ":" legacy])
  env.map fun (k, v) => (k, if k.toLower == "path" then replacement else v)

structure Invocation where
  dir : String
  pkg : Json
  event : String
  script : String
  args : List String := []
  extra : Environment := []
  bins : List String := []
  deriving BEq, Repr

def Invocation.withPaths (inv : Invocation) (root : String) (base : Environment)
    (dirs : List String) : Environment :=
  let env := base.overlay (inv.extra ++ packageEnv inv.pkg)
  let gyp := Path.absolute root "node_modules/node-gyp/bin/node-gyp.js"
  let env := env.overlay [("npm_config_node_gyp", gyp),
    ("npm_package_json", Path.absolute inv.dir "package.json"),
    ("npm_lifecycle_event", inv.event), ("npm_lifecycle_script", inv.script)]
  let shim := Path.absolute root "node_modules/@npmcli/run-script/lib/node-gyp-bin"
  prependPath env (inv.bins ++ dirs ++ [shim])

def Invocation.env (inv : Invocation) (root : String) (base : Environment) : Environment :=
  inv.withPaths root base (binDirectories inv.dir)

end Vnpm.Lifecycle
