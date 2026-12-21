import Vnpm.Runtime.Trees
import Vnpm.Runtime.Stamp
import Vnpm.Graph.Sbom.CycloneDX
import Vnpm.Graph.Sbom.Spdx

namespace Vnpm.SbomCommand

open CLI Config Vnpm.Runtime Graph

def options (cfg : Layers) (members : List Target) (tree : Tree) : Sbom.Options :=
  let selected := members.filterMap fun item => do
    guard item.workspace.isSome
    let loc := Path.relative tree.opts.root item.path
    let n ← tree.node? loc
    guard (!n.isRoot)
    return n.name
  { omitted := (Dependencies.resolve cfg).omitTypes.map Value.render
    workspaces := cfg.get "workspaces" != some (.flag false), members := selected
    virtual := cfg.flag "package-lock-only", purpose := cfg.string "sbom-type" "library" }

def workspaceWarnings (cfg : Layers) (members : List Target) (tree : Tree) : String :=
  let label := paint (cfg.string "color" == "always") "94" "39" "workspaces"
  String.join (members.filterMap fun member => do
    let name ← member.workspace
    let reason ← match tree.opts.workspaces.lookup name with
      | none => some "in filter set, but not in workspaces"
      | some path =>
        if tree.nodes.contains (Path.relative tree.opts.root path) then none
        else some "in filter set, but no workspace folder present"
    return logLines cfg "warn" (label ++ " " ++ name ++ " " ++ reason))

def run (loaded : Loaded) (doc : CommandDoc) : IO CLI.Result := do
  let cfg := loaded.config
  let members ← match ← targets loaded true with
    | .error e => return e
    | .ok targets => pure targets
  let format := cfg.string "sbom-format"
  if format.isEmpty then
    return usageError cfg doc "" "Must specify --sbom-format flag with one of: cyclonedx, spdx."
  let opts := { graphOptions loaded with root := loaded.paths.base cfg.isGlobal }
  let virtual := cfg.flag "package-lock-only"
  let lockOptions : Lockfile.Options := {requested := (cfg.string "lockfile-version").toNat?}
  let source ← if virtual then loadVirtual opts lockOptions else loadActual opts lockOptions true
  let tree ← match source with
    | .error e =>
      if virtual then return usageError cfg doc "" "A package-lock.json file is required in package-lock-only mode"
      return graphError cfg "sbom" opts.root e
    | .ok t => pure t
  let settings := options cfg members tree
  let warnings := workspaceWarnings cfg members tree
  let emit := fun (r : CLI.Result) => {r with stderr := warnings ++ r.stderr}
  let result ← match Sbom.inventory tree settings with
    | .error e => return emit (commandError cfg e.code e.message)
    | .ok inv =>
      let stamp : Sbom.Stamp := ⟨← uuid, ← nowISO, cfg.toolVersion⟩
      pure (if format == "cyclonedx" then Sbom.CycloneDX.output inv settings stamp
        else Sbom.Spdx.output inv settings stamp)
  match result with
  | .error e => return emit (commandError cfg e.code e.message)
  | .ok doc => return emit (.output (doc.render "  "))

end Vnpm.SbomCommand
