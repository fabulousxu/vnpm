import Lean.Data.Json
import Vnpm.Arborist.Timers
import Vnpm.Runtime.TreeAudit
import Vnpm.Runtime.Unpack
import Vnpm.Runtime.TreeScripts
import Vnpm.Lifecycle.LinkedBuild
import Vnpm.Arborist.Preview
import Vnpm.Arborist.Plan
import Vnpm.Arborist.Printable
import Vnpm.Arborist.Save
import Vnpm.Arborist.Log
import Vnpm.Arborist.Query

namespace Tests.Arborist

open Vnpm Vnpm.Arborist

def config : Settings := ⟨"/root/project","/home/person",false,1704067200123,fun _ => 0⟩

def probe (s : String) : Lean.Json := Id.run do
  let .ok (.arr [.str cwd,.str home,.arr words]) := Json.parse s | return .null
  let .ok opts := Options.parse {config with cwd, home} (words.filterMap Json.string?) | return .null
  return .str opts.json.render

def switches (s : String) : Lean.Json := Id.run do
  let .ok (.arr words) := Json.parse s | return .null
  let .ok o := Options.parse config (words.filterMap Json.string?) | return .null
  let cfg := ({} : Config.Layers).set .cli (Plan.layer o)
  let names := ["dry-run", "package-lock-only", "ignore-scripts", "offline",
    "bin-links", "format-package-lock", "rebuild-bundle", "install-links",
    "prefer-offline", "prefer-online", "foreground-scripts", "ignore-extension"]
  let bs := names.map fun key => Lean.Json.bool (cfg.flag key)
  return .arr (bs ++ [Lean.Json.bool (cfg.get "workspaces" != some (.flag false))]).toArray

def inventory (s : String) : Lean.Json := Id.run do
  let .ok (.arr rows) := Json.parse s | return .null
  let nodes := rows.map fun row =>
    Graph.Node.create "/tmp/inventory" (row.text "location") (row.get "package")
  let report := Graph.Inventory.fields.map fun field =>
    let idx := Graph.Inventory.build field nodes
    let groups := idx.keys.map fun key =>
      Json.arr [.arr key.toList, .arr ((idx.query key).map fun n => .str n.location)]
    (field.label, Json.arr groups)
  return .str (Json.obj report).render

def queries : IO Unit := do
  let a := Graph.Node.create "/project" "node_modules/a"
    (.obj [("licences", .arr [.obj [("type", .str "MIT")], .str "ignored"])])
  let b := Graph.Node.create "/project" "node_modules/b" (.obj [("license",.str "ISC")])
  let c := Graph.Node.create "/project" "node_modules/c"
    (.obj [("licence",.str "MIT"), ("funding",.obj [("url", .str "test")])])
  let d := Graph.Node.create "/project" "node_modules/d" (.obj [])
  let nodes := [b,d,c,a]
  unless Query.listing (Query.counts nodes) == "2 MIT\n1 ISC\n1 undefined" &&
      (Query.queryLicense nodes (.str "MIT")).map (·.name) == ["c","a"] &&
      (Query.queryLicense nodes (.str "undefined")).map (·.name) == ["d"] &&
      (Query.queryFunding nodes (some (.str "c"))).map (·.name) == ["c"] &&
      (Query.queryFunding nodes (some (.str "a"))).isEmpty do
    throw (IO.userError "Inventory order, metadata and selection")
  let .ok opts := Options.parse config ["license",".","ISC"] | throw (IO.userError "query")
  unless Query.operand opts == some (.str "ISC") do throw (IO.userError "positional query")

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

def plan : IO Unit := do
  for (args,expected) in [([], "latest"), (["--tag=rc"], "latest"), (["--default-tag=beta"], "beta"),
      (["--tag=next", "--default-tag=rc"], "rc")] do
    let .ok opts := Options.parse config ("ideal" :: args) | throw (IO.userError "tag option")
    unless (Plan.layer opts).bindings.lookup "tag" == some (.text expected) do
      throw (IO.userError s!"wrong default tag {args}")
  let .ok o := Options.parse config ["ideal", "--add=x", "--add=y", "--rm=a", "--update=p",
      "--update=q", "--save-type=optional", "-w", "child", "--include-workspace-root", "--no-save",
      "--save-bundle", "--no-package-lock", "--ignore-scripts", "--offline"] |
    throw (IO.userError "ideal command")
  let .ok change := Plan.change o | throw (IO.userError "ideal requests")
  let opts := Plan.input config.home o {}
  unless change.add == ["x","y"] && change.remove == ["a"] && change.update == ["p","q"] &&
      !change.updateAll && change.saveBundle && change.workspaces == ["child"] && change.includeRoot &&
      !opts.useLock && !Plan.save o && opts.graph.root == config.cwd &&
      (Plan.layer o).bindings.lookup "offline" == some (.flag true) do
    throw (IO.userError ("ideal input: " ++ o.json.render))
  let .error bad := Plan.names (.arr [.str "p",.bool false]) "add" |
    throw (IO.userError "accepted non-string request")
  unless bad.code == "EINVALIDARG" do throw (IO.userError bad.code)
  let .ok o := Options.parse config ["ideal","--save-type=bad"] |
    throw (IO.userError "expected parsed saveType")
  let .error e := Plan.change o | throw (IO.userError "accepted invalid saveType")
  unless e.message == "Invalid saveType bad" do throw (IO.userError e.message)

def timers : IO Unit := do
  let .ok phases := Timers.start [] "idealTree" 7 | throw (IO.userError "start")
  let .ok openTimers := Timers.start phases "idealTree:#root" 8 |
    throw (IO.userError "nested start")
  let .error _ := Timers.start openTimers "idealTree" 9 |
    throw (IO.userError "concurrent start of the same timer")
  let .error _ := Timers.stop openTimers "idealTree:#root" 6 |
    throw (IO.userError "nonmonotone duration")
  let .ok (elapsed, rest) := Timers.stop openTimers "idealTree:#root" 16 |
    throw (IO.userError "nested stop")
  unless elapsed == 8 && rest == phases do throw (IO.userError "wrong elapsed time")
  let .error _ := Timers.stop rest "idealTree:#root" 17 |
    throw (IO.userError "stopped a closed timer twice")
  let .ok (elapsed, rest) := Timers.stop rest "idealTree" 17 |
    throw (IO.userError "outer stop")
  unless elapsed == 10 && rest.isEmpty do throw (IO.userError "pending timers")
  let .ok o := Options.parse config ["ideal","--global","--save-type=unsupported"] |
    throw (IO.userError "parse")
  let .error msg := o.check | throw (IO.userError "did not reject invalid constructor argument")
  unless msg == "Error: Invalid saveType unsupported" do throw (IO.userError msg)

def failures : IO Unit := do
  let file := "/tmp/a' folder/package.json"
  let err : Graph.Error := ⟨"ENOENT", Log.openHeader ++ file ++ "'"⟩
  unless Log.fileInfo "/project" err.message == ("open",file) &&
      Log.fileInfo "/project" "missing" == ("lstat","/project") &&
      Log.requester none == [] && Log.requester (some "") == [("requiredBy", .str ".")] &&
      Log.requester (some "pkgs/a") == [("requiredBy", .str "pkgs/a")] do
    throw (IO.userError "file operation and original workspace attribution")

def previews : IO Unit := do
  for cmd in ["prune", "reify"] do
    for (flags, expected) in [
        ([], Preview.Action.finish), (["--dry-run=0"], .print none),
        (["--dry-run","--package-lock-only"], .missingDiff),
        (["--dry-run","--save"], .print (some .hidden)),
        (["--dry-run","--save","--install-strategy=linked"], .print (some .project)),
        (["--dry-run","--save","--install-strategy=linked","--global"], .print (some .hidden))] do
      let .ok o := Options.parse config (cmd :: flags) | throw (IO.userError "parse preview")
      unless Preview.decide o == expected do throw (IO.userError "wrong preview target")
  let n := Graph.Node.create "/home/a" "node_modules/b" (.obj [])
  let link := Graph.Node.create "/home/a" "node_modules/b" (.obj []) (some "packages/b")
  unless Preview.describe (.change n link) false ==
      "CHANGE node_modules/b { from: null, to: 'file:../packages/b' }" &&
      Preview.describe (.add link) false == "ADD node_modules/b file:../packages/b" &&
      Preview.describe (.remove n) false == "REMOVE node_modules/b" do
    throw (IO.userError "diff entry formatting")

def cacheRequests : IO Unit := do
  let sri := "sha512-" ++ String.ofList (List.replicate 86 'A') ++ "=="
  let weaker := "sha1-" ++ String.ofList (List.replicate 27 'A') ++ "="
  let options := Integrity.parse (weaker ++ " " ++ sri)
  unless Runtime.Unpack.candidates options ==
      [["content-v2","sha512","00","00",String.ofList (List.replicate 124 '0')]] &&
      (Runtime.Unpack.candidates (Integrity.parse (weaker ++ " sha512-short"))).isEmpty &&
      (Runtime.Unpack.candidates []).isEmpty do throw (IO.userError "Content address selection")
  let paths := Runtime.Unpack.probePaths
  unless paths true (some (weaker ++ " " ++ sri)) == Runtime.Unpack.candidates options &&
      (paths false (some sri)).isEmpty && (paths true none).isEmpty &&
      (paths true (some (weaker ++ " sha512-short"))).isEmpty do
    throw (IO.userError "Batch cache candidates")
  let .ok spec := Package.Spec.resolve ⟨"/root/project","/home/person"⟩ "p" "file:archive.tgz" |
    throw (IO.userError "Local tarball spec")
  let node : Graph.Node := {
    location := "node_modules/p", name := "p", path := "/root/project/node_modules/p",
    realpath := "/root/project/node_modules/p", pkg := .obj [], resolved := "file:archive.tgz", integrity := sri}
  let request : Runtime.Unpack.Request := ⟨node, spec, true, false, some sri, true⟩
  let cold := request.afterProbe false
  unless (request.afterProbe true).lookup && !cold.lookup && !(cold.afterProbe true).lookup &&
      cold.claim == some sri && cold.spec == spec && cold.node.location == node.location do
    throw (IO.userError "A later write must not reopen a cold lookup")
  let some (h,_) := Runtime.CacheRepair.address sri | throw (IO.userError "Missing address")
  let discard := Runtime.CacheRepair.evict h
  let bad := {h with digest := "bad"}
  unless discard bad 1 true true && !discard h 1 true true && !discard bad 2 true true &&
      !discard bad 1 false true && !discard bad 1 true false &&
      !discard {bad with alg := .sha256} 1 true true &&
      (Runtime.CacheRepair.address (sri ++ " " ++ weaker)).isNone do
    throw (IO.userError "Cache cleanup may only evict confirmed corrupt files")
  let eligible := fun a b c => Runtime.Unpack.eligible a b c "https://example.invalid" (some sri)
  unless eligible false false false && !eligible true false false && !eligible false true false &&
      !eligible false false true && !Runtime.Unpack.eligible false false false "" (some sri) &&
      !Runtime.Unpack.eligible false false false "file:/archive" none do
    throw (IO.userError "Cache stream eligibility")

-- install.js #8726, extending the locked case with a digest on the
-- re-resolved dependency (see check_peer_optional_install.py).
open Runtime.Unpack in
def cacheDispatch : IO Unit := do
  let some base := Registry.Address.parse "https://example.invalid/repo/" |
    throw (IO.userError "registry URL")
  let make := fun (name : String) (claim : Option String) => do
    let url := base.format ++ name ++ ".tgz"
    let .ok spec := Package.Spec.resolve ⟨"/project","/home/person"⟩ name url |
      throw (IO.userError "registry archive")
    let node := Graph.Node.create "/project" ("node_modules/" ++ name) (.obj [])
    return ({node := {node with resolved := url, integrity := claim.getD ""}, spec,
             direct := true, pinnedGit := false, claim, lookup := claim.isSome} : Request)
  let digest := "sha512-" ++ String.ofList (List.replicate 86 'A') ++ "=="
  let hit ← make "hit" (some digest)
  let early ← make "early" none
  let miss := hit.afterProbe false
  let jobs := fun (r : Request) => dispatch [(.queued r, true), (.queued early, false)]
  let delayed := jobs miss
  let names := fun (b : Batch) => b.jobs.map (·.node.location)
  unless delayed.settle && names delayed == [early.node.location, hit.node.location] &&
      !(jobs hit).settle && names (jobs hit) == [hit.node.location, early.node.location] &&
      !(dispatch [(.queued miss, true)]).settle && !(dispatch [(.queued early, false)]).settle do
    throw (IO.userError "Only mixed cache misses defer the probed group")
  let job := Job.queued miss
  let warm := Job.queued hit
  let other := Job.queued early
  let duplicate := Runtime.HttpClient.repeatedURLs ([job, warm, other, job, job].filterMap Job.pendingURL)
  unless duplicate.size == 1 && duplicate.contains hit.node.resolved &&
      job.initialMiss duplicate && !warm.initialMiss duplicate && !other.initialMiss duplicate &&
      !(Job.single hit.node).initialMiss duplicate && !job.initialMiss {} do
    throw (IO.userError "Only pending remote transfers share the initial HTTP miss")
  unless job.servedBy base && !job.servedBy {base with host := "elsewhere.invalid"} &&
      !job.servedBy {base with path := "/rep/"} do
    throw (IO.userError "Archive must be below the configured registry directory")
  let rejected : Runtime.HttpClient.PackageError := {status := some 404, result := .failure "missing"}
  unless delayed.deferHttp rejected && !(jobs hit).deferHttp rejected &&
      !delayed.deferHttp {code := "ECANCELED", result := .failure "canceled"} &&
      !delayed.deferHttp {code := "EINTEGRITY", result := .failure "bad digest"} do
    throw (IO.userError "Interruption and integrity failures are immediate")
  let missing := some (.error {rejected with code := "ETARGET"} : Runtime.InstallDownload.Selected)
  unless delayed.deferFailure false rejected none && !delayed.deferFailure true rejected none &&
      delayed.deferFailure false {rejected with status := none} missing &&
      !delayed.deferFailure true {rejected with status := none} missing do
    throw (IO.userError "Optional transfer failures must go to retention")
  let cfg := Config.Layers.set {} .cli {bindings := [
    ("registry", .text base.format), ("@else:registry", .text "https://elsewhere.invalid/repo/")]}
  let version := fun name raw => do
    let .ok spec := Package.Spec.resolve ⟨"/project","/home/person"⟩ name raw |
      throw (IO.userError "version request")
    return Job.queued {early with spec}
  let queued ← version "foo" "1.0.0"
  let otherScope ← version "@else/foo" "1.0.0"
  let range ← version "foo" "^1"
  let together := fun a b => versionBatch cfg base [(a, true), (b, false)]
  unless together job queued && !together warm queued && !together job range &&
      !together job otherScope && !together (.single hit.node) queued &&
      !together (.failed hit.node rejected) queued && !together job other do
    throw (IO.userError "registry metadata scheduling barriers")
  let .start _ req := Transfer.begin true queued | throw (IO.userError "compact lookup")
  let .expand _ fallback := (Transfer.start queued req).advance none |
    throw (IO.userError "missing compact lookup fallback")
  let .ready _ (some (.error err)) := (Transfer.expand queued fallback).advance (.error rejected) |
    throw (IO.userError "lost full metadata failure")
  unless err.status == some 404 && fallback == req &&
      delayed.deferSelection (some (.error {rejected with code := "ETARGET"})) &&
      !delayed.deferSelection (some (.error {rejected with code := "ECANCELED"})) do
    throw (IO.userError "version selection failures")

def hooks : IO Unit := do
  let cfg : Config.Layers := {}
  let i : Lifecycle.Invocation :=
    {dir := "/app",pkg := .obj [],event := "install",script := "echo here"}
  let e := i.env "/npm" [("npm_lifecycle_event","outside"), ("npm_package_json","old")]
  unless e.lookup "npm_lifecycle_event" == some "install" &&
      e.lookup "npm_package_json" == some "/app/package.json" do
    throw (IO.userError "lifecycle environment")
  let capture := fun s => Runtime.BuildScripts.captured cfg i ⟨s," test \n".toUTF8," warn ".toUTF8⟩
  let result := fun s => Runtime.TreeScripts.outcome (capture s)
  unless (capture (.exited 0)).lines.isEmpty && (capture (.exited 2)).lines == ["test","warn"] &&
      result (.exited 255) == some (.num 255,.null) &&
      result (.signaled 15) == some (.null,.str "SIGTERM") &&
      result (.failed 2) == some (.str "ENOENT",.null) &&
      result (.failed 22) == none && ((capture (.failed 22)).result cfg).isSome do
    throw (IO.userError "script results")
  unless Lifecycle.LinkedBuild.includeRoot {bypass := true} false &&
      !Lifecycle.LinkedBuild.includeRoot {bypass := true, ignore := true} false &&
      !Lifecycle.LinkedBuild.includeRoot {bypass := true} true &&
      !Lifecycle.LinkedBuild.includeRoot {} false do throw (IO.userError "linked root bypass")

def rejection : IO Unit := do
  let body := "echo script"
  let n := Graph.Node.create "/project" "node_modules/p" (.obj [("_id",.str "p@1")])
  let status := Runtime.Script.Failure.status n.path "sh" body 7
  let token := "npm_" ++ String.ofList (List.replicate 36 'A')
  let some issue := Runtime.TreeScripts.problem n "install" (.str body)
    ⟨some status,some (token, "err")⟩ false | throw (IO.userError "missing failure")
  let diagnostic := Log.failure "/project" ⟨"",issue.message⟩ false {script := issue.fields}
  unless !diagnostic.contains token && diagnostic.contains "stdout: 'npm_***'" &&
      diagnostic.contains "stderr: 'err'" && diagnostic.contains "pkgid: 'p@1'" &&
      diagnostic.contains "code: 7" && diagnostic.contains "signal: null" do
    throw (IO.userError "script failure reporting or redaction")
  let kill := Runtime.Script.Failure.signal n.path "sh" body "SIGTERM"
  let some signal := Runtime.TreeScripts.problem n "install" (.str body) ⟨some kill,none⟩ true |
    throw (IO.userError "dropped termination")
  unless signal.message == "process terminated" && signal.fields == [("signal",some (.str "SIGTERM"))] do
    throw (IO.userError "signal vs. optional command failure")

def retirement : IO Unit := do
  let old := Graph.Node.create "/a" "node_modules/x" (.obj [])
  let newer := Graph.Node.create "/a" "node_modules/y" (.obj [])
  let entry := fun edit parent => (Runtime.Retirement.shallow ⟨edit,parent⟩).map (·.path)
  unless entry (.add newer) "" == none && entry (.remove old) "" == some old.path &&
      entry (.change old newer) "" == some old.path && entry (.remove old) "nested" == none &&
      Runtime.Retirement.leaf old.path "/+1=b3CdE5uP" == ".x-1b3CdE5u" do
    throw (IO.userError "Wrong retirement selection")

def audit : IO Unit := do
  for (args,expected) in [([],false),(["--fix"],true),(["--no-fix"],false),
      (["--fix=true"],true),(["--fix=false"],false),(["--fix=1"],false),(["--fix=0"],false),
      (["--fix","--no-fix"],false),(["--no-fix","--no-fix"],false),(["--fix","--fix"],true)] do
    let .ok o := Options.parse config ("audit" :: args) | throw (IO.userError "fix flags")
    unless Plan.fix (o.arb.get "fix") == expected do throw (IO.userError s!"fix authorization {args}")
  for (args,expected) in [([],true),(["--audit"],true),(["--no-audit"],false),
      (["--audit","--no-audit"],false),(["--no-audit","--audit"],false),
      (["--no-audit","--no-audit"],false),(["--audit","--audit"],true)] do
    let .ok o := Options.parse config ("reify" :: args) | throw (IO.userError "audit flags")
    unless Plan.audit (o.arb.get? "audit") == expected do throw (IO.userError "audit veto")
  for raw in ["https://user@example.invalid/","invalid","https://example.invalid/?token=yes",
      "https://example.invalid/foo#fragment"] do
    if let .ok _ := Runtime.AuditClient.endpoint {} (some (.str raw)) then
      throw (IO.userError "invalid audit registry")
  let url := "https://example.invalid/audit/"
  let .ok cfg := Runtime.AuditClient.endpoint {} (some (.str url)) |
    throw (IO.userError "audit endpoint rejected")
  unless cfg.string "registry" == url do throw (IO.userError "audit endpoint changed")

def auditLabels : IO Unit := do
  let pkg := Json.obj [("name",.str "p"), ("version",.str "1.0.0")]
  let loc := "node_modules/p"
  let root := Graph.Node.create "/project" "" (.obj [])
  let n := Graph.Node.create "/project" loc pkg
  let .ok t := Graph.Tree.build {root := "/project", home := "/home"} [root,n] |
    throw (IO.userError "audit labels fixture")
  let old : Graph.Tree := {t with flags := t.flags.insert loc {extraneous := true, optional := true}}
  let showFlags := fun src change => (Runtime.Reify.auditLabels (some old) src change t).flagsAt loc
  unless (showFlags .virtual false).optional && !(showFlags .virtual false).extraneous &&
      !(showFlags .actual false).optional && !(showFlags .virtual true).optional &&
      !(Runtime.Reify.priorLabel old {n with integrity := "changed"} {}).optional &&
      !(Runtime.Reify.priorLabel old {n with pkg := pkg.set "version" (.str "1.1.0")} {}).optional do
    throw (IO.userError "reused audit flags without matching inventory")

def advisoryEntries : IO Unit := do
  let one := Json.obj [("id",.num 17)]
  let two := Json.obj [("id",.num 18)]
  let .ok entries := AuditReport.entries (.obj [("p",.arr [one,two]), ("q",.arr [two])]) |
    throw (IO.userError "invalid report")
  unless entries == [("p", one), ("p", two), ("q", two)] do
    throw (IO.userError "wrong report order")
  for item in [Json.bool false,.str "one",.num 9,.null] do
    let .error e := AuditReport.entries (.obj [("p",.arr [item])]) |
      throw (IO.userError "scalar advisory")
    unless e.started == (if item == .null then none else some "p") do
      throw (IO.userError "advisory constructor")
  let groups : Audit.Bulk.Groups := Std.HashMap.ofList [("p",[])]
  unless Runtime.TreeAudit.inScope groups [("p",one)] && !Runtime.TreeAudit.inScope groups entries do
    throw (IO.userError "foreign metadata accepted")

def recheck : IO Unit := do
  let root := Graph.Node.create "/app" "" (.obj [])
  let p := Graph.Node.create "/app" "node_modules/p" (.obj [("name",.str "p"),("version",.str "1.0.0")])
  let .ok t := Graph.Tree.build {root := "/app",home := "/home"} [root,p] |
    throw (IO.userError "repair graph")
  let .ok scope := Audit.Bulk.scope t [] {} | throw (IO.userError "repair selection")
  let source := Json.obj [("id",.num 18)]
  let ok := Json.obj [("p",.arr [source])]
  let .ok xs := Runtime.TreeAudit.verify scope ok | throw (IO.userError "valid report rejected")
  unless xs == [("p",source)] do throw (IO.userError "wrong report")
  for bad in [ok.set "outside" (.arr [source]),ok.set "p" (.arr [.null]),ok.set "p" (.num 1)] do
    if let .ok _ := Runtime.TreeAudit.verify scope bad then throw (IO.userError "unsafe re-audit")
  let err : CLI.Result := {exitCode := 1,errorCode := "EAUDIT"}
  let opts : Runtime.InstallAudit.Options := {verify := some Runtime.TreeAudit.verify}
  if (← opts.blocked none).isSome then throw (IO.userError "no report to validate")
  let some result ← opts.blocked (some (.error err)) | throw (IO.userError "lost immediate failure")
  unless result.errorCode == err.errorCode do throw (IO.userError "wrong immediate failure")
  let queue ← IO.mkRef (.pending (pure (some (.error err),"")) : Runtime.InstallAudit.Slot Runtime.InstallAudit.Output)
  let opts := {opts with pending := some queue}
  for _ in [:2] do
    let some failure ← opts.blocked none | throw (IO.userError "lost concurrent failure")
    unless failure.errorCode == err.errorCode do throw (IO.userError "wrong concurrent failure")

def run : IO Unit := do
  -- workspaces/arborist/bin/lib/options.js has bare Array types.
  for name in ["add","rm","omit","update","workspaces"] do
    let .ok o := Options.parse config ["actual",".","a","--no-" ++ name ++ "=dev","b"] |
      throw (IO.userError "negated array")
    let expected := Json.arr [.bool false]
    let result := if name == "update" then Json.obj [("names",expected)] else expected
    unless o.args == ["a","dev","b"] && o.arb.get name == result do
      throw (IO.userError s!"negated {name}: {o.json.render}")
  recheck
  advisoryEntries
  auditLabels
  audit
  retirement
  rejection
  hooks
  for (values, ok) in [(["true","true"], true), (["true","true","true"],true),
      (["false","false"],false), (["false","true"],false), (["true","no","true"],false),
      (["true","null"],false)] do
    let .ok o := Options.parse config ("prune" :: values.map ("--dangerously-allow-all-scripts=" ++ ·)) |
      throw (IO.userError "repeat parse")
    let cfg := ({} : Config.Layers).set .cli (Plan.layer (Plan.executionOptions o))
    unless cfg.flag "dangerously-allow-all-scripts" == ok do throw (IO.userError "repeated grants")
  unless !Plan.repeated (.arr []) && !Plan.repeated (.arr [.bool true, .arr [.bool true]]) do
    throw (IO.userError "non-boolean or empty grants")
  cacheRequests
  cacheDispatch
  previews
  let .ok o := Options.parse config ["reify","--dry-run=0","--ignore-scripts=1","--offline=always",
      "--package-lock-only=0","--dangerously-allow-all-scripts=anything"] |
    throw (IO.userError "direct boolean options")
  let cfg := ({} : Config.Layers).set .cli (Plan.layer o)
  unless cfg.flag "dry-run" && cfg.flag "ignore-scripts" && cfg.flag "package-lock-only" &&
      cfg.flag "offline" && !cfg.flag "dangerously-allow-all-scripts" do
    throw (IO.userError "untyped boolean option lost a guard or authorized scripts")
  failures
  timers
  plan
  diagnostics
  queries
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
