import Lean.Data.Json
import Vnpm.Documentation.Manual

namespace Tests.Manual
open Vnpm Vnpm.CLI Vnpm.Documentation

/-- test/lib/docs.js compares the CLI help and the Markdown renderer in one
    snapshot. Pass each part separately to the external snapshot reader. -/
def probe (input : String) : Lean.Json := Id.run do
  let .ok request := Json.parse input | return .null
  match request with
  | .str name =>
    let .ok doc := topic name | return .null
    return Lean.toJson [doc.usage, doc.synopsis, doc.description]
  | .arr [.str config, .str root, .str version, .arr names] =>
    let some commands := names.mapM (fun name => do
      let key ← name.string?
      catalog.find? (·.name == key)) | return .null
    return .str (Usage.overviewText config root false (Usage.namesFor commands) version)
  | .obj [] =>
    return Lean.Json.mkObj [
      ("all", Lean.toJson (definitions.map Definition.key)),
      ("flat", Lean.toJson ((definitions.filter (·.flatten)).map Definition.key)),
      ("other", Lean.toJson ((definitions.filter (!·.flatten)).map Definition.key)),
      ("config", .str configText), ("shorthands", .str shorthandText)]
  | _ => return .null

private def reject (case : String) (out : Except String α) : IO Unit := do
  if let .ok _ := out then throw (IO.userError ("unexpected success: " ++ case))

def run : IO Unit := do
  -- npm blocks a missing placeholder. vnpm also rejects duplicates.
  reject "missing usage" (transform "commands/npm-access.md" configMarker)
  reject "missing options" (transform "commands/npm-access.md" usageMarker)
  reject "duplicate usage" (transform "commands/npm.md" (usageMarker ++ usageMarker))
  reject "bad command" (transform "commands/npm-unknown.md" usageMarker)
  reject "missing shorthands" (transform "using-npm/config.md" configMarker)
  reject "missing config" (transform "using-npm/config.md" shorthandMarker)
  reject "bad frontmatter" (render "using-npm/page.md" "---\nmissing")
  reject "unknown option" (findDefinition "not-an-option")
  reject "missing page value" (renderAll (.obj [("commands/npm.md", .null)]))
  reject "bad batch" (renderAll (.arr []))
  let .ok page := render "using-npm/page.md" "---\nname: @VERSION@\n---\n\n\nv@VERSION@\n" |
    throw (IO.userError "manual render")
  unless page == "---\nname: @VERSION@\n---\n\nv" ++ npmVersion ++ "\n" do
    throw (IO.userError "unexpected header or body")
  let .ok npx := topic "npx" | throw (IO.userError "npx manual")
  unless npx.description.isEmpty && npx.usage.isEmpty && npx.synopsis.startsWith "```bash\nnpx " do
    throw (IO.userError "npx should only have the exec synopsis")
  let .ok trust := topic "trust" | throw (IO.userError "trust manual")
  unless trust.description.contains "#### Flags" && trust.description.contains "(required)" &&
      !trust.synopsis.contains "```bash" do throw (IO.userError "subcommand descriptions")

end Tests.Manual
