import Lean.Data.Json
import Tests.InstallDiff
import Vnpm.Install.Isolated.Layout
import Vnpm.Runtime.IsolatedKey
import Vnpm.Install.Isolated.Hidden
import Vnpm.Install.Isolated.Sweep

namespace Tests.Isolated

open Vnpm Graph Install.Isolated

def probe (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "expected isolated layout input")
  let .ok t := InstallDiff.load (d.get "ideal") | throw (IO.userError "invalid linked tree")
  let opts := InstallDiff.options d
  let .ok g := project t {omitted := opts.omitted, inert := opts.inert, patches := opts.patches} |
    throw (IO.userError "could not project tree")
  let table ← match ← Runtime.Isolated.keys g with
    | .error e => throw (IO.userError e.message)
    | .ok index => pure index
  let plan ← match layout g table with
    | .error e => throw (IO.userError e.message)
    | .ok result => pure result
  return Lean.toJson (plan.all.map fun e =>
    Lean.Json.arr #[.str e.kind.label,.str e.path,.str e.name,Lean.toJson e.target,.str e.resolved,.bool e.optional])

-- Arborist isolated-reifier.js, #assignCommonProperties and #processEdges.
-- The optional proxy and the local link to the same workspace coexist
-- in one cycle. They contribute two rows and a single physical self-link.
private def optionalMember : IO Unit := do
  let .ok input := Json.parse r#"{
    "nodes": {
      "":{"name":"app","workspaces":["packages/*"],"dependencies":{"p":"*"}},
      "packages/w":{"name":"w","version":"2.0.0","dependencies":{"p":"*"},"peerDependencies":{"w":"*"}},
      "node_modules/p":{"name":"p","version":"1.0.0","optionalDependencies":{"w":"*"}}
    },
    "ws":{"w":"/p/packages/w"},"links":{"node_modules/w":"packages/w"},"legacy":true
  }"# | throw (IO.userError "invalid optional member fixture")
  let .ok g := (InstallDiff.load input).bind (project · {}) | throw (IO.userError "optional member tree")
  let p := "node_modules/p"
  let w := "packages/w"
  unless (g.out w).dirs == [w] && (g.out p).optional == [w] do
    throw (IO.userError "legacy link or optional workspace missing")
  let .ok text := keyText g p | throw (IO.userError "optional member key")
  unless text == "p@1.0.0->w@2.0.0->w@undefined::null,p@1.0.0->w@2.0.0::null,p@1.0.0::null" do
    throw (IO.userError ("incorrect proxy paths: " ++ text))
  let .error short := visit g (start g p) "" {} 2 | throw (IO.userError "prematurely stopped at local proxy")
  unless short.message == "Store traversal exceeded inventory" do throw (IO.userError short.message)
  let .error missing := keyText g "absent" | throw (IO.userError "no error for missing proxy")
  unless missing.message == "Missing store dependency absent" do throw (IO.userError missing.message)
  let .ok l := layout g ((({} : Graph.Map String).insert p "p@1-store").insert w "w@undefined-local") |
    throw (IO.userError "optional member layout")
  let links := l.all.filter (·.kind == .link)
  unless (links.filter (·.origin == w)).map (·.path) == ["packages/w/node_modules/w"] &&
      links.any (fun e => e.path == "packages/w/node_modules/p" && e.target == some (base "p@1-store" ++ "/node_modules/p")) do
    throw (IO.userError "optional workspace displaced local links")

-- diff.js: restrict the selected member's dependency closure to real
-- links. A synthetic link in loadActual can still connect a workspace.
private def scopedMembers : IO Unit := do
  let .ok input := Json.parse r#"{
    "nodes":{
      "":{"name":"app","workspaces":["pkg/*"]},
      "pkg/a":{"name":"a","version":"1.0.0","optionalDependencies":{"b":"*"}},
      "pkg/b":{"name":"b","version":"1.0.0","dependencies":{"q":"*"}},
      "node_modules/q":{"name":"q","version":"1.0.0"}
    },
    "ws":{"a":"/p/pkg/a","b":"/p/pkg/b"},
    "links":{"node_modules/a":"pkg/a","node_modules/b":"pkg/b"}
  }"# | throw (IO.userError "invalid linked selection fixture")
  let .ok actual := InstallDiff.load input | throw (IO.userError "actual workspace graph")
  let .ok g := project actual {} | throw (IO.userError "projected workspace graph")
  let keys : Graph.Map String :=
    .ofList [("pkg/a","a-local"),("pkg/b","b-local"),("node_modules/q","q@1-key")]
  let .ok l := layout g keys | throw (IO.userError "workspace layout")
  let f : Filter := {names := ["a"]}
  let .ok physical := plan l f {} | throw (IO.userError "physical filter")
  let .ok merged := plan l f {actual := some actual} | throw (IO.userError "merged filter")
  let material := fun (p : Plan) => (p.changes.filter Item.physical).map (·.path)
  unless (g.out "pkg/a").optional == ["pkg/b"] && (material physical).isEmpty &&
      material merged == [base "q@1-key" ++ "/node_modules/q","pkg/b/node_modules/q"] do
    throw (IO.userError s!"workspace filter used logical edges: {material physical}, {material merged}")

def run : IO Unit := do
  optionalMember
  scopedMembers
  let .ok input := Json.parse r#"{"nodes":{"":{"dependencies":{"p":"*"}},"node_modules/p":{"name":"p","version":"1.0.0"}}}"# |
    throw (IO.userError "invalid test tree")
  let .ok g := (InstallDiff.load input).bind (project · {}) | throw (IO.userError "project graph")
  let .ok l := layout g (({} : Graph.Map String).insert "node_modules/p" "p@1-key") |
    throw (IO.userError "test store")
  let .ok fresh := plan l {} {} | throw (IO.userError "linked plan")
  let [store,link] := fresh.changes | throw (IO.userError "missing store and link")
  let .ok present := plan l {} {present := .ofList [store.path,link.path]} | throw (IO.userError "repeat plan")
  let .ok records := hiddenRecords l false | throw (IO.userError "hidden metadata")
  unless present.changes.isEmpty && present.retainedLinks.length == 1 &&
      (records.get "node_modules/p").text "resolved" == store.path &&
      records.get? (base "p@1-key") == some (.obj []) && (sweep l {}).keys.contains "p@1-key" do
    throw (IO.userError "incorrect repeat or hidden layout")
  let member := {link with kind := .member, name := "p", resolved := ""}
  let both := (({l with order := #[], rows := {}} : Layout).add "p" member).add link.path link
  let .ok reused := plan both {} {present := .ofList [link.path]} |
    throw (IO.userError "linked member diff")
  let [change] := reused.report.visits | throw (IO.userError "missing linked descriptor change")
  let .change old new := change.edit | throw (IO.userError "unexpected link operation")
  unless old.name == member.name && new.name == link.name && reused.changes.isEmpty &&
      (reused.retainedLinks.map (·.path)) == [link.path] do
    throw (IO.userError "link descriptor changed the write set")
  for path in ["../p",".git/node_modules/p","node_modules/q","package.json"] do
    if (tasks l [{link with path}]).toOption.isSome then throw (IO.userError ("bad write: " ++ path))
  unless orphan "/p" "/p/node_modules/x" {} "x" (.link "../local") &&
      !orphan "/p" "/p/node_modules/x" {} "x" (.link "../../p-other/local") do
    throw (IO.userError "linked cleanup scope")
  for key in [".","..","a/../x","/x","@s/p/x","@s/..","abc/.git","a/b","a//c"] do
    if (location key "p").isSome then throw (IO.userError ("store key allowed: " ++ key))
  for name in ["..","../../p","@s/../p",".git","/absolute","node_modules"] do
    if (location "p@1-x" name).isSome then throw (IO.userError ("store name allowed: " ++ name))
  let digest ← Runtime.Isolated.shake ""
  -- First 128 bits of SHAKE256("") and their unpadded URL encoding.
  let expected : Array UInt8 := #[0x46,0xb9,0xdd,0x2b,0x0b,0xa8,0x8d,0x13,
    0x23,0x3b,0x3f,0xeb,0x74,0x3e,0xeb,0x24]
  if digest.data != expected || token digest != "RrndKwuojRMjOz_rdD7rJA" then
    throw (IO.userError ("SHAKE256 token: " ++ token digest))
  IO.println "Isolated storage path and digest checks passed."

end Tests.Isolated
