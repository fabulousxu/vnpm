import Vnpm.Graph.Query.Response
import Vnpm.Runtime.Trees

namespace Vnpm.QueryCommand

open CLI Config Vnpm.Runtime Graph

def expectResults (want : Bool) (count : Nat) : Option String :=
  if want == (count != 0) then none
  else some ("Expected " ++ (if want then "" else "no ") ++ s!"results, got {count}")

def expectation (cfg : Layers) (count : Nat) : Option String := Id.run do
  if let some (.flag expected) := cfg.get "expect-results" then return expectResults expected count
  let some (.number n) := cfg.get "expect-result-count" | return none
  if toString n == toString count then return none
  let plural := if toString n == "1" then "" else "s"
  return some s!"Expected {n} result{plural}, got {count}"

def warn (cfg : Layers) (text : String) : String :=
  logLines cfg "warn" (paint (cfg.string "color" == "always") "94" "39" "query" ++ " " ++ text)

def output (cfg : Layers) (rows : List Json) (warnings : String) : Result :=
  let outcome := expectation cfg rows.length
  let note := (outcome.map (warn cfg)).getD ""
  {stdout := (Json.arr rows).render "  " ++ "\n", stderr := warnings ++ note,
   exitCode := if outcome.isSome then 1 else 0}

def scopes (tree : Tree) (members : List Target) : List String :=
  members.filterMap fun item => do
    if item.workspace.isNone then return ""
    let loc := Path.relative tree.opts.root item.path
    guard (loc.isEmpty || (tree.node? loc).any (·.workspace))
    return loc

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO CLI.Result := do
  let layer := loaded.config.atSource .cli
  let cfg := loaded.config.set .cli {layer with bindings := ("json", .flag true) :: layer.bindings}
  let loaded := {loaded with config := cfg}
  let members ← match ← targets loaded with
    | .error e => return e
    | .ok targets => pure targets
  let opts := graphOptions loaded
  let virtual := cfg.flag "package-lock-only"
  let lockOptions : Lockfile.Options := {requested := (cfg.string "lockfile-version").toNat?}
  let input ← if virtual then loadVirtual opts lockOptions else loadActual opts lockOptions true
  let tree ← match input with
    | .error e =>
      if virtual then return usageError cfg doc "" "A package-lock.json file is required in package-lock-only mode"
      return graphError cfg "query" opts.root e
    | .ok tree => pure tree
  let query := args.headD ""
  let targets := scopes tree members
  let warnings := fun n => String.join (List.replicate n
    (warn cfg "usage of :semver() with no parameters is deprecated"))
  match Query.response (Query.context tree virtual) targets query 0 with
  | .error e count =>
    let result := commandError cfg e.code e.message
    return {result with stderr := warnings count ++ result.stderr}
  | .ok rows count => return output cfg rows (warnings count)

end Vnpm.QueryCommand
