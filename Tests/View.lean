import Vnpm.Commands.View
import Vnpm.Registry.View
import Vnpm.Data.Display

namespace Tests.View

open Vnpm Vnpm.Registry.View

-- test/lib/commands/view.js injects this packument instead of fetching Git.
-- Exercise the same root policy, selector and renderer with the original TAP bytes.
private def gitTagsWithoutTime : IO Unit := do
  let cfg := ({} : Config.Layers).set .cli {bindings := [
    ("color",.text "always"), ("unicode",.flag false), ("allow-git",.text "root"), ("tag",.text "latest")]}
  let .ok spec := Package.Spec.parse ⟨"/app", "/home"⟩ "https://github.com/npm/gray" |
    throw (IO.userError "invalid hosted repository")
  let .git repo := spec.source | throw (IO.userError "expected a Git source")
  unless (repo.hosted.map (·.project)) == some "npm/gray" &&
      (Registry.SourcePolicy.check cfg spec true).isNone &&
      (Registry.SourcePolicy.check cfg spec false).map (·.code) == some "EALLOWGIT" do
    throw (IO.userError "allow-git=root policy")
  let .ok pkg := Json.parse r#"{
    "_id":"gray","name":"gray",
    "dist-tags":{"latest":"1.1.0","beta":"1.2.0-beta","alpha":"1.2.0-alpha","old":"1.0.0","stable":"1.1.0"},
    "versions":{"1.1.0":{"name":"gray","version":"1.1.0",
      "dist":{"shasum":"b","tarball":"http://gray/1.1.0.tgz","fileCount":1}}}
  }"# | throw (IO.userError "invalid gray fixture")
  let .ok data := prepare pkg "*" (cfg.string "tag") false | throw (IO.userError "select gray")
  let .ok out := ViewCommand.render cfg [] data 0 | throw (IO.userError "render gray")
  let snapshot := "\n\x1b[4m\x1b[36mgray@1.1.0\x1b[39m\x1b[24m | \x1b[31mProprietary\x1b[39m" ++
    " | deps: \x1b[36mnone\x1b[39m | versions: \x1b[36m1\x1b[39m\n" ++
    "\ndist\n.tarball: \x1b[34mhttp://gray/1.1.0.tgz\x1b[39m\n.shasum: \x1b[32mb\x1b[39m\n" ++
    "\ndist-tags:\n\x1b[34mlatest\x1b[39m: 1.1.0\n\x1b[34mstable\x1b[39m: 1.1.0\n" ++
    "\x1b[34mold\x1b[39m: 1.0.0\n\x1b[34mbeta\x1b[39m: 1.2.0-beta\n\x1b[34malpha\x1b[39m: 1.2.0-alpha\n"
  unless out.stdout == snapshot && out.stderr.isEmpty && out.json.isNone do
    throw (IO.userError ("view Git tags without time " ++ reprStr out.stdout))

def run : IO Unit := do
  gitTagsWithoutTime
  -- test/lib/commands/view.js: ranges, ordering, readme and array-valued fields.
  let .ok pkg := Json.parse ("{\"_id\":\"p\",\"dist-tags\":{\"latest\":\"1.1.0\"},\"versions\":{" ++
      "\"1.1.0\":{\"version\":\"1.1.0\",\"readme\":\"inner\",\"x\":[]}," ++
      "\"bogus\":{},\"1.0.0\":{\"version\":\"1.0.0\"}},\"readme\":\"outer\"}") |
    throw (IO.userError "invalid view input")
  let .ok selected := prepare pkg "1" "latest" true | throw (IO.userError "select 1")
  unless (selected.root.get "versions").items == [.str "1.0.0", .str "1.1.0"] &&
      selected.releases.map Prod.fst == ["1.1.0", "1.0.0"] do throw (IO.userError "view order")
  let .ok readme := project selected ["readme"] true | throw (IO.userError "project readme")
  let .ok empty := project selected ["x.name"] true | throw (IO.userError "project empty array")
  let .ok missing := project selected ["missing"] true | throw (IO.userError "missing")
  unless jsonResult readme == some (.arr [.str "outer", .str "outer"]) &&
      jsonResult empty == some (.arr [.obj []]) && jsonResult missing == none do
    throw (IO.userError "view projection shapes")
  let .error e := prepare pkg "2" "latest" false | throw (IO.userError "absent range")
  unless e.id == "p@2" && Display.bytes 1150 == "1.1 kB" && Display.bytes 999950 == "1.0 MB" do
    throw (IO.userError "range diagnostic or size rounding")
  IO.println "Registry view, version ordering, array projections, README and display checks passed."

end Tests.View
