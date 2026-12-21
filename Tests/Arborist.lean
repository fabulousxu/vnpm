import Lean.Data.Json
import Vnpm.Arborist.Printable
import Vnpm.Arborist.Save
import Vnpm.Arborist.Log

namespace Tests.Arborist

open Vnpm Vnpm.Arborist

def config : Settings := ⟨"/root/project","/home/person",false,1704067200123,fun _ => 0⟩

def probe (s : String) : Lean.Json := Id.run do
  let .ok (.arr [.str cwd,.str home,.arr words]) := Json.parse s | return .null
  let .ok opts := Options.parse {config with cwd, home} (words.filterMap Json.string?) | return .null
  return .str opts.json.render

def diagnostics : IO Unit := do
  let .ok opts := Options.parse config ["actual", "--quiet", "--save-hidden", "--timing=always"] |
    throw (IO.userError "diagnostics")
  let graph := opts.graph config.home
  let .ok tree := Graph.Tree.build graph [
      Graph.Node.create graph.root "" (.obj [("dependencies",.obj [("self",.str "*"),("lost",.str "^1")])]),
      Graph.Node.create graph.root "node_modules/self" (.obj [("version",.str "1.0.0")]) (some "")] |
    throw (IO.userError "cycle input")
  let .ok text := Printable.tree tree | throw (IO.userError "cycle print")
  unless text.contains "target: ArboristNode { location: '' }" &&
      text.contains "prod lost@^1 MISSING" && summary tree 12750000 == "read 2 deps in 12.75ms" &&
      duration 30000 true == "0.00003s" do throw (IO.userError text)
  let .error message := Printable.node (Printable.prepare tree) (Graph.Node.create graph.root "" .null)
      0 {} 0 | throw (IO.userError "unbounded render")
  unless message == "Diagnostic tree nesting limit exceeded" do throw (IO.userError message)
  unless Save.plan opts .actual false == [.hidden] && Save.plan opts .virtual false == [] &&
      Save.targets .actual true true false == [.project,.hidden] &&
      Save.targets .actual true false true == [.hidden] do throw (IO.userError "Lock selection")
  unless Log.format 218 .warn false " first\n   second \n" == "218 warn first\n218 warn    second\n" &&
      Log.visible "warn" .info true && !(Log.visible "silent" .info true) do
    throw (IO.userError "multiline and forced output")
  let invalid := {opts with arb := opts.arb.set "lockfileVersion" (.str "2")}
  let valid := {opts with arb := opts.arb.set "lockfileVersion" (.num 2)}
  unless invalid.check.isOk == false && valid.check.toOption == some {requested := some 2} do
    throw (IO.userError "typed lock version")

def run : IO Unit := do
  diagnostics
  let .ok o := Options.parse config ["--command=license","--path=~/src","MIT","--quiet","--logs"] |
    throw (IO.userError "Arborist options")
  unless o.args == ["MIT"] && o.loglevel == "warn" && o.timing == .bool false &&
      o.arb.text "path" == "/home/person/src" &&
      o.logfile == some "/root/project/arb-log-2024-01-01T00_00_00_123Z.log" do
    throw (IO.userError ("Arborist defaults: " ++ o.json.render))
  let .ok o := Options.parse config ["reify",".","-fg","-w","app","--add=p@1","--add=q",
      "--update=a","--update-all","--","--timing"] | throw (IO.userError "Arborist flags")
  unless o.command == some "reify" && o.args == ["--timing"] && o.arb.get "global" == .bool true &&
      o.arb.get "workspaces" == .arr [.str "app"] && o.arb.get "update" == .obj [("all",.bool true)] &&
      o.arb.get "add" == .arr [.str "p@1",.str "q"] && o.arb.get? "updateAll" == none do
    throw (IO.userError ("Arborist updates: " ++ o.json.render))
  IO.println "Arborist command, path, query, updates and logging options passed."

end Tests.Arborist
