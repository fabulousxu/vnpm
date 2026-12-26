import Vnpm.Runtime.Trees
import Vnpm.Runtime.PackageOrder
import Vnpm.CLI.Listing

namespace Vnpm.ListCommand

open CLI CLI.Listing Vnpm.Runtime Config Graph

/-- ll sets the long option before forwarding the original filters to ls. -/
def configure (cfg : Layers) (cmd : String) : Layers :=
  if cmd == "ll" then
    let cli := cfg.atSource .cli
    cfg.set .cli {cli with bindings := ("long", .flag true) :: cli.bindings}
  else cfg

def options (cfg : Layers) (args selected : List String) : Graph.Listing.Options :=
  { args, selected, all := cfg.flag "all", depth := (cfg.string "depth").toInt?
    omitted := (Dependencies.resolve cfg).omitTypes.map Value.render
    links := cfg.flag "link", linked := cfg.string "install-strategy" == "linked"
    workspaces := cfg.get "workspaces" != some (.flag false), includeRoot := cfg.flag "include-workspace-root" }

def issues (cfg : Layers) (malformed : Bool) (problems : List String) : CLI.Result :=
  if malformed then PackageError.malformed cfg "Failed to parse root package.json" false
  else if problems.any (!·.startsWith "extraneous:") then
    commandError cfg "ELSPROBLEMS" (String.intercalate "\n" problems)
  else {}

def status (visible filter : Bool) (err : CLI.Result) :=
  if !visible && filter then (1 : UInt32) else err.exitCode

def output (cfg : Layers) (tree : Tree) (s : Graph.Listing.State)
    (long filter : Bool) : CLI.Result := Id.run do
  let malformed := ((tree.node? "").bind (·.error)).any (·.code == "EJSONPARSE")
  let err := issues cfg malformed s.problems
  if cfg.flag "json" then
    let problems := if malformed then s.problems ++
        ["error in " ++ tree.opts.root ++ ": Failed to parse root package.json"]
      else s.problems
    let some (body, visible) := assemble s (jsonItem long problems malformed) |
      return .failure "vnpm: empty listing"
    let combined := if err.stdout.isEmpty then body
      else merge body ((Json.parse err.stdout).toOption.getD .null)
    return {err with stdout := combined.render "  " ++ "\n", exitCode := status visible filter err}
  if cfg.flag "parseable" then return {err with stdout := parseable s long ++ "\n"}
  if long && s.items.any (·.missingBy.isSome) then
    return commandError cfg "" "Cannot read properties of undefined (reading 'description')"
  let color := cfg.stdoutColor
  let some (branch, visible) := assemble s (human tree long filter color) |
    return .failure "vnpm: empty listing"
  let message := paint color "0" "0" (branch.render (cfg.flag "unicode"))
  return {err with stdout := message ++ "\n", exitCode := status visible filter err}

def rankedOptions (node : String) (tree : Tree) (opts : Graph.Listing.Options) :
    IO (Except String Graph.Listing.Options) := do
  let names := Graph.Listing.orderInputs tree
  if !names.any (Archive.PackageOrder.needed .workspace) then return .ok opts
  let reply ← match ← Runtime.PackageOrder.request node .workspace names id with
    | .error msg => return .error msg
    | .ok reply => pure reply
  let some ranks := Graph.Listing.rankTable names reply | return .error "Invalid listing rank count or bounds"
  return .ok {opts with ranks := some ranks}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO CLI.Result := do
  let cfg := configure loaded.config doc.path
  let project ← match ← projectTree {loaded with config := cfg} doc.path true with
    | .error e => return e
    | .ok project => pure project
  let opts ← match ← rankedOptions loaded.ctx.nodeExe project.tree (options cfg args project.selected) with
    | .error msg => return commandError cfg "" msg
    | .ok opts => pure opts
  match Graph.Listing.collect project.tree opts with
  | .error e => return graphError cfg doc.path project.tree.opts.root e
  | .ok s => return output cfg project.tree s (cfg.flag "long") (!args.isEmpty)

end Vnpm.ListCommand
