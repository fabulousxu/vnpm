import Vnpm.Commands.Trust

namespace Tests.Trust

open Vnpm Registry.Trust

-- test/lib/trust-cmd.js: logOptions has distinct text and JSON projections.
private def renderSettings (fields : Option Json.Fields) (urls : Json.Fields := [])
    (json := false) (inferred : List String := []) : IO String := do
  let cfg := ({} : Config.Layers).set .cli {bindings := [("json", .flag json)]}
  let result ← Runtime.RegistryAPI.run do
    TrustCommand.settings cfg fields .null inferred urls
    return {}
  unless result.exitCode == 0 && result.stderr.isEmpty do throw (IO.userError "unexpected settings error")
  return result.stdout

private def optionDisplay : IO Unit := do
  unless (← renderSettings none).isEmpty && (← renderSettings none (json := true)) == "{}\n" do
    throw (IO.userError "missing settings")
  -- An absent property represents undefined in ordered JSON fields.
  let mixed : Json.Fields := [("type", .str "test"), ("id", .str "test-id"), ("nullField", .null),
    ("validField", .str "value"), ("zero", .num 0), ("false", .bool false), ("empty", .str "")]
  unless (← renderSettings (some mixed)) ==
      "\ntype: test\nid: test-id\nvalidField: value\nzero: 0\nfalse: false\nempty: \n\n" do
    throw (IO.userError "null and falsey fields")
  unless (← renderSettings (some mixed) (json := true)) == (Json.obj mixed).render "  " ++ "\n" do
    throw (IO.userError "JSON field projection")
  let values : Json.Fields := [("type", .str "github"), ("id", .str "test-id"),
    ("repository", .str "npm/cli"), ("file", .str "workflow.yml")]
  let expected := "\ntype: github\nid: test-id\nrepository: npm/cli\nfile: workflow.yml\n\n"
  for urls in [[], [("repository", Json.null)], [("file", .str ""), ("unused", .str "unrelated")]] do
    unless (← renderSettings (some values) urls) == expected do
      throw (IO.userError "empty or unrelated links")
  let urls := (Claims.github "workflow.yml" "npm/cli" "").urls
  unless (← renderSettings (some values) urls (inferred := ["repository"])) ==
      "\ntype: github\nid: test-id\nrepository: npm/cli (from package.json)\nfile: workflow.yml\n\n" ++
      "https://github.com/npm/cli\nhttps://github.com/npm/cli/blob/HEAD/.github/workflows/workflow.yml\n\n" do
    throw (IO.userError "ordered trust links and inference")

-- test/lib/base-cmd.js: flags are projected onto the command's definitions.
private def baseDefinitions : IO Unit := do
  let mountain : CLI.OptionDoc :=
    ⟨"mountain", "mountain", "--mountain=<mountain>", "Your favorite mountain", "m",
      ["peak", "summit"], [], false, false⟩
  for (value, extra) in [("kilimanjaro", []), ("denali", [("bug", Config.Value.flag true)])] do
    let expected : Config.Bindings := [("mountain", .text value)]
    let .ok flags := CLI.Definitions.select (extra ++ expected) mountain |
      throw (IO.userError "known flag rejected")
    unless flags == expected do throw (IO.userError "command flag projection")
  let some parent := CLI.lookupDoc? "" "trust" | throw (IO.userError "missing trust command")
  let .ok empty := CLI.Definitions.parse {} parent ["trust"] 0 |
    throw (IO.userError "empty command definitions rejected")
  unless (CLI.Usage.flags parent).isEmpty && empty.options.isEmpty && empty.positional.isEmpty do
    throw (IO.userError "unexpected flags with no definitions")
  let table := CLI.Definitions.table [mountain]
  for raw in [["--peak=denali"], ["--summit=denali"], ["-m", "denali"]] do
    let .ok state := raw.foldlM (CLI.Argv.stepWith table) {} |
      throw (IO.userError s!"command alias rejected: {raw}")
    let .ok flags := CLI.Definitions.select state.finish.options mountain |
      throw (IO.userError s!"command alias conflict: {raw}")
    unless flags == [("mountain", .text "denali")] && state.finish.positional.isEmpty do
      throw (IO.userError s!"alias or positional leaked from command flags: {raw}")

-- test/lib/base-cmd.js: the first scan queues --id's value as a positional.
-- The second scan may consume it while another copy remains a positional.
private def positionalWarnings : IO Unit := do
  let some doc := CLI.lookupDoc? "trust" "revoke" | throw (IO.userError "missing revoke command")
  let notice := CLI.Argv.positionalNotice "abc123"
  for (tail, expected) in [([], []), (["def456"], []), (["abc123"], [notice])] do
    let raw := ["trust", "revoke", "--id", "abc123"] ++ tail
    let .ok initial := CLI.Argv.parse raw | throw (IO.userError "global positional scan")
    unless initial.warnings == [notice] do throw (IO.userError "missing initial positional warning")
    let .ok result := CLI.Definitions.parse {} doc raw 1 initial.warnings |
      throw (IO.userError "command positional scan")
    unless result.options == [("id", .text "abc123")] && result.positional == tail &&
        result.warnings == expected do throw (IO.userError s!"incorrect command warnings: {tail}")
  let raw := ["trust", "revoke", "--id", "abc123", "abc123", "extra"]
  let .error bad := CLI.Definitions.parse {} doc raw 1 [notice] |
    throw (IO.userError "excess positionals accepted")
  unless bad.errorCode == "EUSAGE" && !bad.stderr.contains notice do
    throw (IO.userError "positional warning emitted before usage error")
  let other := CLI.Argv.positionalNotice "def456"
  unless CLI.Definitions.retained [notice, other, notice] ["abc123"] == [notice, notice] &&
      CLI.Definitions.retained [notice, notice] ["def456"] == [] do
    throw (IO.userError "positional warning multiplicity")
  let sensitive := "https://user:private@example.invalid/r"
  let raw := ["trust", "revoke", "--id", sensitive, sensitive]
  let .ok initial := CLI.Argv.parse raw | throw (IO.userError "private global scan")
  let .ok result := CLI.Definitions.parse {} doc raw 1 initial.warnings |
    throw (IO.userError "private command scan")
  unless result.warnings == [CLI.Argv.positionalNotice "***"] do
    throw (IO.userError "private positional warning disclosed its value")

private def subcommandTimers : IO Unit := do
  for (words, name) in [(["trust", "revoke"], some "trust:revoke"),
      (["stage", "list"], some "stage:list"), (["trust"], none), (["trust", "missing"], none),
      (["prefix"], some "prefix")] do
    let args : CLI.Argv := {positional := words}
    unless CLI.Trace.commandName? args words.head? == name do
      throw (IO.userError s!"unexpected timer name: {words}")
  let key := "command:trust:revoke"
  let inner := CLI.Trace.timed key 4 7
  let warning := CLI.Trace.event .warn key ""
  let other := CLI.Trace.timed "command:trust:list" 3 6
  let single := CLI.Trace.closeCommand [warning, other] "trust:revoke" 2 9
  let outer := CLI.Trace.closeCommand [warning, inner] "trust:revoke" 2 9
  unless single.level == .timing && single.key == key && single.elapsed == some 7 &&
      outer.level == .silly && outer.elapsed.isNone &&
      outer.body == "Tried to end timer that doesn't exist: command:trust:revoke" do
    throw (IO.userError "nested command timer closure")

def run : IO Unit := do
  optionDisplay
  baseDefinitions
  positionalWarnings
  subcommandTimers
  let some doc := CLI.lookupDoc? "trust" "github" | throw (IO.userError "missing trust definition")
  let raw := ["trust","github","--repo","a/b","--file=ci.yml","--env","prod","--allow-staged-publish"]
  let .ok args := CLI.Definitions.parse {} doc raw 1 | throw (IO.userError "trust flags")
  unless args.positional.isEmpty && args.options.lookup "repository" == some (.text "a/b") do
    throw (IO.userError "unexpected repository/positionals")
  for extra in [["--allow-stage-publish"],["--repository=a/b"],["--environment=prod"],["a","b"]] do
    let .error _ := CLI.Definitions.parse {} doc (raw ++ extra) 1 | throw (IO.userError "ambiguous flag")
  let pkg := Json.obj [("name",.str "@s/pkg"),("repository",.obj [("url",.str "gitlab:g/sub/p")])]
  let .ok p := plan .github "" args.options pkg | throw (IO.userError "github plan")
  unless p.inferred == ["package"] && p.name == "@s/pkg" && p.warning == some .wrongHost &&
      p.claims == .github "ci.yml" "a/b" "prod" && p.permissions == .arr [.str "createStagedPackage"] &&
      (p.submit true true).isNone && (p.submit false false).isNone && (p.submit false true).isSome do
    throw (IO.userError "trust origin, grants or submission")
  let .ok q := plan .gitlab "" args.options pkg | throw (IO.userError "gitlab plan")
  unless q.claims == .gitlab "ci.yml" "g/sub/p" "prod" && q.inferred == ["package","project"] do
    throw (IO.userError "gitlab project inference")
  let .error _ := plan .github "" [] pkg | throw (IO.userError "requires explicit permission")
  let id := "01234567-89ab-cdef-0123-456789ABCDEF"
  let opts : Config.Bindings := [("org-id",.text id),("project-id",.text id),("pipeline-definition-id",.text id),
    ("vcs-origin",.text "github.com/o/r"),("context-id",.text id),("context-id",.text id.toLower)]
  let .ok c := circle opts | throw (IO.userError "valid CircleCI")
  unless (c.json.get "oidc.circleci.com/context-ids").items == [.str id.toLower,.str id] do
    throw (IO.userError "context order")
  for key in ["org-id","project-id","pipeline-definition-id","context-id","vcs-origin"] do
    let .error _ := circle ((key,.text "bad") :: opts) | throw (IO.userError "invalid CircleCI")
  for key in [".","..","","bad\nid"] do
    unless (revocation false key).isNone do throw (IO.userError "unsafe revoke")
  let some (path,op) := revocation false "a b/c" | throw (IO.userError "revoke id")
  unless path == "trust/a%20b%2Fc" && op.method == .delete && op.data.isNone do
    throw (IO.userError "revoke path or method")
  let passwd := "https://user:private@example.invalid/r"
  unless Config.publicIds (passwd ++ " " ++ id) == "https://user:***@example.invalid/r " ++ id &&
      Config.redact id == "***" do throw (IO.userError "public ID redaction")
  IO.println "Trusted publisher permissions, previews, identities, aliases and confirmations passed."

end Tests.Trust
