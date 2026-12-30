import Vnpm.Api.ExecJob
import Vnpm.Runtime.ApiExecCache
import Vnpm.Runtime.ApiTrust
import Vnpm.Runtime.ApiChannel
import Vnpm.Runtime.TreeResolve
import Vnpm.Runtime.ExecuteInstall
import Vnpm.Runtime.TreeScripts

namespace Vnpm.Runtime.ApiExecJob

open Vnpm.Api ExecJob

private def failure (e : CLI.Result) : Api.Error :=
  {code := e.errorCode, message := Config.redact e.stderr.trimAscii.toString}

def job (state : ApiChannel.State) (op : Operation) (j : Job) : IO (Except Api.Error Reify.Context) := do
  let opts := options j
  let .ok lock := opts.check | return .error invalid
  let some node ← ApiTrust.node | return .error invalid
  unless ← ApiStore.safeParents j.cache do return .error ApiExecCache.refusal
  let .ok (.str dir) ← ApiExecCache.prepare j.key | return .error ApiExecCache.refusal
  if dir != j.dir then return .error ApiExecCache.refusal
  Transaction.requireRoot dir
  let ctx := { (← Runtime.context) with nodeExe := node }
  let l : TreeLog.Listener := {pid := ← IO.Process.getPID,opts}
  let base ← match ← TreeResolve.prepare l ctx .reify lock with
    | .error e => return .error (ApiFunding.graphError dir e)
    | .ok c => pure c
  let cfg := configuration j base.cfg
  let client := {base.session.client with
    cfg, relay := some (ApiChannel.relay state cfg)
    gitInspection := ExecJob.Git.lookup (ExecJob.Git.grants op j)}
  let result := {base with
    loaded.config := cfg, loaded.exportConfig := cfg, session.client := client
    config.graph.extensionHost := none, access := access j
    linkRoots := Install.GlobalLayout.directories ⟨ctx.cwd,ctx.home⟩ j.add}
  if let .error e := IdealInput.validate result.config result.change then
    return .error (ApiFunding.graphError dir e)
  return .ok result

def realize (op : Operation) (ctx : Reify.Context) : IO (Except CLI.Result Graph.Tree) := do
  match op with
  | .ideal => return (← Reify.resolve ctx).map (·.tree)
  | .reify =>
    match ← Reify.reify ctx with
    | .error e => return .error e
    | .ok done =>
      if let some e ← Reify.onChanges ctx done then return .error e
      return .ok done.tree

def childError (issue : TreeScripts.Problem) : Api.Error :=
  let fields := issue.fields.filterMap fun (key,v) =>
    v.map fun value => (if key == "code" then "childCode" else key,value)
  {message := issue.message,details := fields, code := "EAPISCRIPT"}

/-- Preserve structured errors even when CLI rendering would discard them.
    Observed optional failures do not turn a successful install into an error. -/
def solve (op : Operation) (ctx : Reify.Context) : IO Result := do
  let causes ← IO.mkRef ({} : Causes)
  let settled := fun (out : Except Resolve.Failure Resolve.Solution) => do
    if let .error f := out then
      let cause := f.rejection.error.reason
      if !cause.code.isEmpty || !cause.message.isEmpty then
        let e : Api.Error := {code := cause.code,message := Config.redact cause.message}
        causes.modify fun c => {c with solver := some e}
  let unpack := fun (issue : HttpClient.PackageError) => do
    if !issue.code.isEmpty && !issue.message.isEmpty then
      let e : Api.Error := {code := issue.code,message := Config.redact issue.message}
      causes.modify fun c => {c with download := some e}
  let build : BuildScripts.Observer := {
    strict := fun msg => causes.modify fun c =>
      {c with strict := some {code := "ESTRICTALLOWSCRIPTS",message := Config.redact msg}}
    rejected := fun n event body result interrupted => do
      if let some issue := TreeScripts.problem n event body result interrupted then
        causes.modify fun c => {c with child := c.child <|> some (childError issue)} }
  let prepared := {ctx with observer := {settled,unpackFailure := unpack,build}}
  match ← realize op prepared with
  | .error e => return .error ((← causes.get).choose (failure e))
  | .ok t => return .ok (project t)

def handle (state : ApiChannel.State) (method : String) (data : Json) : IO Result := do
  let some op := operation method | return .error unknown
  let j ← match read data with
    | .error e => return .error e
    | .ok j => pure j
  match ← job state op j with
  | .error e => return .error e
  | .ok ctx => solve op ctx

end Vnpm.Runtime.ApiExecJob
