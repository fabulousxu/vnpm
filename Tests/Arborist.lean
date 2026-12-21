import Lean.Data.Json
import Vnpm.Arborist.Options

namespace Tests.Arborist

open Vnpm Vnpm.Arborist

def config : Settings := ⟨"/root/project","/home/person",false,1704067200123,fun _ => 0⟩

def probe (s : String) : Lean.Json := Id.run do
  let .ok (.arr [.str cwd,.str home,.arr words]) := Json.parse s | return .null
  let .ok opts := Options.parse {config with cwd, home} (words.filterMap Json.string?) | return .null
  return .str opts.json.render

def run : IO Unit := do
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
