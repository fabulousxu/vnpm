import Vnpm.CLI.Argv
import Vnpm.Config.Paths
import Vnpm.Config.Before
import Vnpm.Data.Object
import Vnpm.Package.Update

namespace Vnpm.Arborist

open Config

structure Settings where
  cwd : String
  home : String
  colors : Bool := false
  now : Int := 0
  offset : Int → Int := fun _ => 0

/-- The bin-only flags and the arguments passed to the Arborist constructor
    are separate objects. Preserve any remaining query operands in the former. -/
structure Options where
  command : Option String
  args : List String
  loglevel : String
  colors : Bool
  timing : Json
  logfile : Option String
  arb : Json
  deriving Repr, BEq

namespace Options

def table : CLI.Argv.Table := {
  types := [("add", .strings), ("rm", .strings), ("omit", .strings), ("update", .strings),
    ("workspaces", .strings), ("global", .switch), ("force", .switch), ("global-style", .switch),
    ("prefer-dedupe", .switch), ("legacy-peer-deps", .switch), ("update-all", .switch),
    ("before", .value), ("path", .path), ("cache", .path), ("command", .text),
    ("loglevel", .text), ("colors", .switch), ("timing", .color), ("logfile", .text)]
  shorts := [("quiet", ["--loglevel", "warn"]), ("logs", ["--logfile", "true"]),
    ("w", ["--workspaces"]), ("g", ["--global"]), ("f", ["--force"])]
  abbreviations := true }

def camel (s : String) : String := String.ofList (convert s.toList)
where
  convert : List Char → List Char
    | '-' :: c :: rest => c.toUpper :: convert rest
    | c :: rest => c :: convert rest
    | [] => []

def value (cfg : Settings) (key : String) (raw : Value) : Option Json := do
  let s := raw.render
  let t := table.types.lookup key
  if t == some .text then return .str s
  if t == some .path then
    guard (raw != .flag true)
    return .str (Path.resolveHome cfg.cwd cfg.home s)
  if key == "before" then
    let ms ← match ← Before.parse s with
      | .utc ms => some ms
      | .wall ms => some (Before.localInstant cfg.offset ms)
    return .str (Registry.ReleaseTime.iso (← Before.clip ms))
  match s with
  | "true" => return .bool true
  | "false" => return .bool false
  | "null" => return .null
  | _ => return .str s

def insert (raw : Json) (key : String) (v : Json) : Json :=
  let old := raw.get? key
  let kind := table.types.lookup key
  if kind == some .strings || (kind.isNone && old.isSome) then
    let prev := match old with
      | some (.arr values) => values
      | _ => old.toList
    raw.set key (.arr (prev ++ [v]))
  else raw.set key v

def fields (cfg : Settings) (bindings : Bindings) : Json := Id.run do
  let mut data := Json.obj []
  -- nopt validates after accumulation. A final invalid scalar deletes
  -- the flag, and the first insertion determines its enumeration order.
  for (key, raw) in bindings.reverse do
    let scalar := (table.types.lookup key).any (!·.multiple)
    if scalar && (data.get? key).isSome then continue
    let input := if scalar then (bindings.lookup key).getD raw else raw
    let some v := value cfg key input | continue
    data := insert data key v
  return .object (data.fields.map fun (key,v) => (camel key,v))

/-- An explicit command or path consumes no positional argument. -/
def shift (supplied : Option String) (args : List String) : Option String × List String :=
  match supplied with
  | some s => (some s, args)
  | none => (args.head?, args.tail)

def update (all names : Option Json) : Option Json :=
  if !(all.any Package.Update.truthy || names.any Package.Update.truthy) then none
  else match all with
    | some (.bool b) => some (.obj [("all", .bool b)])
    | some value => if value != .null then some (.obj [("all", value)]) else
        names.map fun ns => .obj [("names", ns)]
    | none => names.map fun ns => .obj [("names", ns)]

def filename (cfg : Settings) (s : String) : String :=
  let stamp := ((Registry.ReleaseTime.iso cfg.now).replace "." "_").replace ":" "_"
  let name := if s == "true" || s.isEmpty then "arb-log-" ++ stamp ++ ".log" else s
  Path.resolveHome cfg.cwd cfg.home name

def binKeys := ["command", "loglevel", "colors", "timing", "logfile", "updateAll"]

def separate (attrs : Json) : Json :=
  .obj (attrs.fields.filter fun (key,_) => !binKeys.contains key)

def derived (cfg : Settings) (data : Json) (args : List String) : Options := Id.run do
  let (command, rest) := shift (data.get "command").string? args
  let (path, remain) := shift (data.get "path").string? rest
  let loglevel := data.text "loglevel" "silly"
  let colors := data.get "colors" (.bool cfg.colors) == .bool true
  let timing := data.get "timing" (.bool (loglevel == "silly"))
  let logfile := (data.get "logfile").string?.map (filename cfg)
  let attrs := data.setIfMissing "path" (.str (Path.resolveHome cfg.cwd cfg.home (path.getD ".")))
  let attrs := attrs.setIfMissing "cache" (.str (cfg.home ++ "/.npm/_cacache"))
  let changes := update (attrs.get? "updateAll") (attrs.get? "update")
  let arb := separate ((attrs.erase "update").assign "update" changes)
  return ⟨command, remain, loglevel, colors, timing, logfile, arb⟩

def parse (cfg : Settings) (args : List String) : Except String Options := do
  let st ← args.foldlM (CLI.Argv.stepWith table) {}
  let argv := st.finish
  return derived cfg (fields cfg argv.options) argv.positional

def json (o : Options) : Json :=
  let bin := (Json.obj [("_", .arr (o.args.map Json.str))]).assign "command" (o.command.map Json.str)
  let bin := (bin.set "loglevel" (.str o.loglevel)).set "colors" (.bool o.colors)
  let bin := (bin.set "timing" o.timing).assign "logfile" (o.logfile.map Json.str)
  .obj [("bin", bin), ("arb", o.arb)]

end Options
end Vnpm.Arborist
