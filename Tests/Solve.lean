import Lean.Data.Json
import Tests.Ideal
import Vnpm.Runtime.Manifests
import Vnpm.Install.Options

namespace Tests.Solve

open Vnpm Vnpm.Runtime

def probe (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "invalid runtime request")
  let args := (d.get "args").items.filterMap Json.string?
  let .ok argv := CLI.Argv.parse args | throw (IO.userError "invalid runtime arguments")
  let ctx ← context
  let .ok loaded ← load ctx argv | throw (IO.userError "cannot load runtime settings")
  let cmd := d.text "command" "install"
  let .ok client ← HttpClient.client loaded cmd | throw (IO.userError "cannot construct runtime client")
  let session ← Manifests.start client
  let config := Install.input loaded cmd
  let change := Install.arguments loaded cmd argv.positional ((d.get "members").items.filterMap Json.string?)
  let s := Install.settings loaded.config cmd client.platform "glibc"
  let notes := fun (xs : Resolve.Notes) => xs.map fun (code, msg) => [code,msg]
  let allow := loaded.config.read .cli "allow-unused-patches" == some (.flag true)
  let answer ← Resolve.run config s session.fetch ⟨ctx.cwd, ctx.home⟩ change ⟨400,64⟩ session.prefetch allow
  let wrap := fun (x : Lean.Json) => do
    return Lean.Json.arr #[x, .str (← session.journal.get).notices]
  match answer with
  | .error e =>
    let diagnostic ← session.diagnostic? e.rejection.error.reason
    let output := Ideal.failed e.rejection (notes e.notes) (diagnostic.bind (·.packageId))
    if let .arr parts := output then
      if !e.dropped.isEmpty then
        return ← wrap (.arr (parts.push (Lean.toJson (e.dropped.map Resolver.Patches.removalNotice))))
    wrap output
  | .ok solution =>
    let result := solution.result
    let engines := result.engineWarnings.map fun n => ["EBADENGINE", n.pkg.text "_id"]
    let warnings := notes solution.notes ++ Ideal.peerWarnings result.warnings ++ engines ++ notes solution.after
    let plan := solution.patches
    let patches := Lean.Json.mkObj <| result.tree.all.map fun n =>
      let patched := plan.byLocation[n.location]?.map (·.json.render)
      (n.location, Lean.Json.arr #[Lean.toJson patched, .bool (plan.removed.contains n.location)])
    let some root := result.tree.node? "" | throw (IO.userError "missing verified root")
    let remaining := ((plan.applyRoot root.pkg).get? "patchedDependencies").map (·.render)
    let removed := plan.dropped.map Resolver.Patches.removalNotice
    wrap (.arr #[.null, Lean.toJson warnings, Ideal.render result, Lean.toJson solution.extensionHash,
      patches, Lean.toJson remaining, Lean.toJson removed])

def run : IO Unit := do
  let cfg := Config.Layers.set {} .cli {bindings := [("allow-directory", .text "root")]}
  let .ok spec := Package.Spec.parse ⟨"/app", "/home/u"⟩ "folder@file:./local" |
    throw (IO.userError "directory spec")
  let req : Resolver.Candidate.Request := {spec, owner := "", root := true, link := false}
  let cached : Manifests.Journal := {manifests := (∅ : Graph.Map Json).insert (Manifests.cacheKey spec) (.obj [])}
  let .reuse _ := Manifests.action cfg req cached | throw (IO.userError "expected permitted cached directory")
  for link in [false, true] do
    let .refuse denied := Manifests.action cfg {req with root := false, link} cached |
      throw (IO.userError "policy bypass with cached directory")
    unless denied.code == "EALLOWDIRECTORY" do throw (IO.userError "wrong policy code")
  unless !Manifests.waiting cfg req cached &&
      !Manifests.waiting cfg {req with root := false} ({} : Manifests.Journal) &&
      Manifests.waiting cfg req {} do throw (IO.userError "fetch turn for local package")
  let .ok web := Package.Spec.parse ⟨"/app", "/home/u"⟩ "compat@npm:@lib/widget@^1" |
    throw (IO.userError "alias spec")
  let some (target,_) := web.registryTarget? | throw (IO.userError "alias target")
  let query := {req with spec := web}
  let cfg := cfg.set .cli {bindings := [("registry",.text "https://example.invalid/")]}
  let sample : Vnpm.Json := .obj [("name",.str "@lib/widget")]
  let docs : Vnpm.Graph.Map Vnpm.Json :=
    ({} : Vnpm.Graph.Map Vnpm.Json).insert (Manifests.documentKey cfg target true) sample
  let partialDocs : Vnpm.Graph.Map Vnpm.Json :=
    ({} : Vnpm.Graph.Map Vnpm.Json).insert (Manifests.documentKey cfg target false) sample
  unless Manifests.waiting cfg query {} && !Manifests.waiting cfg query {documents := docs} &&
      Manifests.waiting cfg query {documents := partialDocs} do
    throw (IO.userError "alias cache, metadata kind")
  -- test/lib/commands/install.js #8726. Distinct dependency specifications
  -- can reuse one packument only if its size is known and below the cutoff.
  let k := Manifests.documentKey cfg target true
  for (doc, cold) in [(sample, true), (sample.set "_contentLength" (.num 0), true),
      (sample.set "_contentLength" (.num 1), false), (sample.set "_contentLength" (.num 999999), false),
      (sample.set "_contentLength" (.num 1000000), true),
      (sample.set "_contentLength" (.num 1000001), true), (sample.set "_contentLength" .null, true)] do
    let stored := Manifests.remember docs k doc
    unless Manifests.waiting cfg query {documents := stored} == cold &&
        stored[k]? == (if cold then none else some doc) do
      throw (IO.userError "packument cache size boundary")
  for (cores, front, rest) in [(1,[1,2,3,4],[]), (2,[1,2,3,4],[]), (3,[1,2,3],[4]),
      (4,[1,2],[3,4]), (6,[],[1,2,3,4])] do
    let mut queue := []
    let mut complete := []
    for job in [1,2,3,4] do
      let (ready, pending) := Manifests.enqueue cores queue job
      complete := complete ++ ready.toList
      queue := pending
    unless complete == front && queue == rest do throw (IO.userError "manifest refill")
  IO.println "Manifest cache use and denial on transitive edges passed."

end Tests.Solve
