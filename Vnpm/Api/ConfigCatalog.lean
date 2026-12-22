import Vnpm.Api.Protocol
import Vnpm.Config.Defaults
import Vnpm.Config.Display

namespace Vnpm.Api.ConfigCatalog

open Config

structure Host where
  windows : Bool := false
  ci : Bool := false
  stderrTTY : Bool := false
  stdoutTTY : Bool := false
  gyp : String := ""
  env : Environment := []
  deriving Inhabited, Repr

def proxyNames := ["http_proxy","https_proxy","proxy","no_proxy"]

def terminal (stdout stderr : Bool) (term : Option String) : Bool :=
  stdout && stderr && term != some "dumb"

def progress (h : Host) : Bool :=
  !h.ci && terminal h.stdoutTTY h.stderrTTY (h.env.lookup "TERM")

def cache (h : Host) : String :=
  if h.windows then envFirst h.env ["LOCALAPPDATA"] "~" ++ "/npm-cache" else "~/.npm"

def rawValue (h : Host) (key : String) (raw : Value) : Json :=
  match key with
  | "node-gyp" => .str h.gyp
  | "cache" => .str (cache h)
  | "progress" => .bool (progress h)
  | "viewer" => .str (if h.windows then "browser" else "man")
  | _ =>
    let value := (environmentDefault h.env h.windows key).getD raw
    match value with
    | .infinity => .obj [("infinite",.bool true)]
    | .text s => if key == "omit" then .arr [.str s] else .str s
    | _ => value.json

def strings (xs : List String) := Json.arr (xs.map Json.str)

def catalogue (h : Host) : Json :=
  let defs := defaultEntries.map fun (k,v) => (k,rawValue h k v)
  let shorts := shorthands.map fun (k,vs) => (k,strings vs)
  .arr [.obj defs,.obj shorts,strings registryKeys,strings proxyNames]

def allowedEnv := ["EDITOR","VISUAL","SYSTEMROOT","ComSpec","SHELL","NO_COLOR",
  "LC_ALL","LC_CTYPE","LANG","NODE_ENV","TERM","LOCALAPPDATA"]

def pair (field : String × Json) : Option (String × String) := do
  guard (allowedEnv.contains field.1)
  return (field.1, ← field.2.string?)

def plan : Json → Result
  | .arr [.bool win,.bool ci,.bool stdout,.bool stderr,.str gyp,.obj fields] => do
    let some env := fields.mapM pair | throw invalid
    return catalogue {windows := win,ci,stdoutTTY := stdout,stderrTTY := stderr,gyp,env}
  | _ => .error invalid

end Vnpm.Api.ConfigCatalog
