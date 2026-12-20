import Vnpm.Install.QuickAudit
import Vnpm.Runtime.AuditGraph

namespace Vnpm.Runtime.InstallAudit

open Config Vnpm.Audit RegistryAPI CLI

abbrev Check := Option (Except Result Report)

def read (node : String) (cl : HttpClient.Client) (tree : Graph.Tree) (names : List String)
    (fix : Bool) : Run (Option Report) := do
  let cfg := cl.cfg
  let s ← take ((Install.QuickAudit.scope tree names cfg).mapError (graphError cfg cl.command tree.opts.root))
  let (answer,notice) ← AuditClient.query node cl s
  log notice
  match answer with
  | .error failure =>
    if fix then throw (AuditClient.error cfg failure)
    return none
  | .ok body =>
    let entries ← value cfg (Bulk.advisories body)
    let analysis ← AuditGraph.analyze cl s entries
    return some (analysis.report tree)

def run (node : String) (cl : HttpClient.Client) (tree : Graph.Tree) (names : List String)
    (fix : Bool) : IO (Check × String) := do
  let (answer,output) ← (read node cl tree names fix).run.run {}
  match answer with
  | .error e => return (some (.error e),output.errors)
  | .ok report => return (report.map Except.ok,output.errors)

end Vnpm.Runtime.InstallAudit
