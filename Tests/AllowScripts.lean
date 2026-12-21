import Lean.Data.Json
import Vnpm.Proofs.AllowScripts
import Tests.GraphProbe

namespace Tests.AllowScripts

open Vnpm Vnpm.Lifecycle Vnpm.Lifecycle.ScriptIdentity Tests.GraphProbe

def incoming (j : Json) : Inbound :=
  let pairs := (j.get "edges").items.map fun e => (e.text "name",e.text "spec")
  ⟨flag j "registry",pairs,j.text "resolved"⟩

def probe (input : String) : Lean.Json := Id.run do
  let .ok j := Json.parse input | return .null
  let ctx : Package.Spec.Context := ⟨"/app","/home"⟩
  let s : Subject := {toInbound := incoming j, ctx, rootReal := "/real"
                      path := j.text "path", realpath := j.text "realpath"
                      links := (j.get "links").items.map incoming
                      inStore := flag j "inStore", bundled := flag j "bundled"}
  let t := (trusted s).map fun x => Lean.Json.arr #[.str x.name,Lean.toJson x.version]
  let d := display s "fake" "9.9.9"
  let keys := (j.get "keys").items.filterMap Json.string?
  let hits := keys.map fun k => [matchesKey s k, matchesKey s k true]
  let verdicts := (j.get "policies").items.map fun p => Lifecycle.AllowScripts.verdict s p.fields
  return .arr #[Lean.toJson t, Lean.toJson [d.1,d.2], Lean.toJson (sources s), Lean.toJson (sourceKey s),
    Lean.toJson hits,Lean.toJson verdicts]

def config (input : Json) : Config.Layers :=
  Config.priority.foldl (fun cfg src =>
    let values := (input.get src.label).items.filterMap Json.string?
    let global := if src == .cli && flag input "isGlobal" then [("global",Config.Value.flag true)] else []
    cfg.set src {bindings := global ++ values.reverse.map (fun v => ("allow-scripts",.text v))}) {}

def resolution (input : String) : Lean.Json := Id.run do
  let .ok j := Json.parse input | return .null
  match Lifecycle.AllowScripts.resolve ⟨"/app","/home"⟩ (config j) j (flag j "skip") with
  | .error message => return .str message
  | .ok r =>
    let policy := if r.entries.isEmpty then Json.null else Json.obj r.entries
    return .arr #[.str policy.render, Lean.toJson r.source, Lean.toJson r.warnings]

def run : IO Unit := do
  let root := Json.obj [("dependencies",.obj [("alias",.str "npm:p@^1")])]
  let pkg := Json.obj [("name",.str "fake"),("version",.str "9.9.9")]
  let node := Graph.Node.create "/app" "node_modules/alias" pkg
  let .ok tree := Graph.Tree.build {root := "/app",home := "/home"}
      [Graph.Node.create "/app" "" root,node] | throw (IO.userError "alias tree")
  let s := subject tree (linkIndex tree) node
  let unknown := {s with resolved := "https://example.invalid/no-version"}
  let pinned := {s with resolved := "https://example.invalid/p/-/p-1.2.0.tgz"}
  let v := Lifecycle.AllowScripts.verdict
  unless v s [("fake",.bool true),("alias",.bool true)] == none &&
      v s [("p",.bool true)] == some true &&
      v unknown [("p@1.2.0",.bool true)] == none &&
      v unknown [("p",.bool true),("p@1.3.0",.bool false)] == some false &&
      v pinned [("p@1.2.0 || 1.3.0",.bool true)] == some true &&
      v pinned [("p@1.2.0",.bool false),("p",.bool true)] == some false &&
      v pinned [("p@^1.0.0",.bool true),("p",.str "true")] == none &&
      v {pinned with bundled := true} [("p",.bool true)] == none do
    throw (IO.userError "untrusted manifest, missing version, exact grants and denial priority")
  let cfg : Config.Layers := ({} : Config.Layers).set .user {bindings := [("allow-scripts",.text "p")]}
  let .ok r := Lifecycle.AllowScripts.resolve s.ctx cfg
      (.obj [("allowScripts",.obj [("a",.bool true),("bad@next",.bool true)])]) |
    throw (IO.userError "policy resolution")
  unless r.source == some "package.json" && r.warnings.length == 2 &&
      r.entries == [("a",Json.bool true)] && v pinned r.entries == none do
    throw (IO.userError "project policy takes precedence without merging")
  IO.println "Script authorization identity, unknown versions, denial and source selection passed."

end Tests.AllowScripts
