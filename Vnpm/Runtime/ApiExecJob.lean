import Vnpm.Api.ExecJob
import Vnpm.Runtime.ApiExecCache
import Vnpm.Runtime.ApiTrust
import Vnpm.Runtime.ApiChannel
import Vnpm.Runtime.TreeResolve
import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.Runtime.ApiExecJob

open Vnpm.Api ExecJob

private def failure (e : CLI.Result) : Api.Error :=
  {code := e.errorCode, message := Config.redact e.stderr.trimAscii.toString}

def job (state : ApiChannel.State) (j : Job) : IO (Except Api.Error Reify.Context) := do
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
  let client := {base.session.client with cfg, relay := some (ApiChannel.relay state cfg)}
  let result := {base with
    loaded.config := cfg, loaded.exportConfig := cfg, session.client := client
    config.graph.extensionHost := none, access := access j
    linkRoots := Install.GlobalLayout.directories ⟨ctx.cwd,ctx.home⟩ j.add}
  if let .error e := IdealInput.validate result.config result.change then
    return .error (ApiFunding.graphError dir e)
  return .ok result

/-- Keep the solver's structured failure. A CLI may render its code in
    stderr without carrying that code in the final CLI.Result. -/
def solve (ctx : Reify.Context) : IO Result := do
  let reason ← IO.mkRef (none : Option Graph.Error)
  let settled := fun (out : Except Resolve.Failure Resolve.Solution) => do
    if let .error f := out then reason.set (some f.rejection.error.reason)
  let prepared := {ctx with observer.settled := settled}
  match ← Reify.resolve prepared with
  | .error e =>
    if let some cause ← reason.get then
      if !cause.code.isEmpty || !cause.message.isEmpty then
        return .error {code := cause.code,message := Config.redact cause.message}
    return .error (failure e)
  | .ok p => return .ok (project p.tree)

def handle (state : ApiChannel.State) (method : String) (data : Json) : IO Result := do
  if method != "exec.ideal" then return .error unknown
  let j ← match read data with
    | .error e => return .error e
    | .ok j => pure j
  match ← job state j with
  | .error e => return .error e
  | .ok ctx => solve ctx

end Vnpm.Runtime.ApiExecJob
