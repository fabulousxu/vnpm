import Lean.Data.Json
import Vnpm.CLI.Argv
import Vnpm.Runtime.Config

open Lean Vnpm.CLI Vnpm.Config

private def inspectArgs (words : List String) : Json :=
  match Argv.parseTraced words with
  | .error e => Json.mkObj [("error", toJson e)]
  | .ok (parsed, cooked) => Json.mkObj [
      ("remain", toJson parsed.positional),
      ("cooked", toJson cooked),
      ("command", toJson parsed.command),
      ("version", toJson parsed.isVersion),
      ("warnings", toJson parsed.warnings)
    ]

private def inspectOptions (ctx : Context) (words : List String) : IO Json := do
  match Argv.parseTraced words ctx.localAddresses with
  | .error e => return Json.mkObj [("error", toJson e)]
  | .ok (parsed, cooked) =>
    let (parsedLayer, events) ← Vnpm.Runtime.cliLayer ctx parsed.options
    -- Same operation as the raw logger listener's Array.join(' ').
    let invalid := events.map fun e => String.intercalate " " (e.map fun v =>
      if v == .null then "" else v.render)
    let raw := Vnpm.Json.arr (events.map fun event => .arr (event.map Value.json))
    let cfg := loadLayer (({} : Layers).set .defaults (defaults ctx)) .cli parsedLayer
    let cli := cfg.atSource .cli
    -- Object.keys still includes properties omitted by JSON.stringify.
    let serialized := cli.keys.filter fun key => !undefinedField key (cli.bindings.lookup key)
    let fields := serialized.map fun key => (key, cli.asJson key .cli)
    let inherited := dynamicPaths.map fun key =>
      (key, ((cfg.read .defaults key).getD .null).json)
    return Json.mkObj [
      ("remain",toJson parsed.positional),
      ("cooked",toJson cooked),
      ("warnings",toJson parsed.warnings),
      ("invalid",toJson invalid),
      ("events",toJson raw.render),
      ("keys",toJson cli.keys),
      ("inherited",toJson (Vnpm.Json.obj inherited).render),
      ("values",toJson (Vnpm.Json.obj fields).render)
    ]

def main (args : List String) : IO Unit := do
  let payload ← (← IO.getStdin).readToEnd
  let inputs ← IO.ofExcept (Json.parse payload >>= fromJson? (α := List (List String)))
  if args == ["--config"] then
    let ctx ← Vnpm.Runtime.context
    return ← IO.println (toJson (← inputs.mapM (inspectOptions ctx))).compress
  let schema := kinds.map fun (name, k) =>
    (name, toJson [k.boolean, k.nullable, k.multiple, k == .text])
  IO.println <| (Json.mkObj [
    ("schema", Json.mkObj schema),
    ("short", Json.mkObj (shorthands.map fun (s, flags) => (s, toJson flags))),
    ("results", toJson (inputs.map inspectArgs))
  ]).compress
