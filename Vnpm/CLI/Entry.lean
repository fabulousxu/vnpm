import Vnpm.CLI.Dispatch
import Vnpm.CLI.Progress
import Vnpm.Runtime.Trace

namespace Vnpm.CLI

def entry (args : List String) : IO UInt32 := do
  let start ← IO.monoMsNow
  let ctx ← Runtime.context
  match Argv.parseTraced args ctx.localAddresses with
  | .error msg => (Result.configError msg).emit
  | .ok (parsed, words) =>
    match ← Runtime.load ctx parsed with
    | .error issue => issue.result.emit
    | .ok loaded =>
      let cfg := loaded.config
      Runtime.InitChannel.withScope fun scope =>
      Runtime.Progress.run cfg.showProgress ((cfg.get "unicode").any Config.Value.truthy) fun terminal => do
        let (loaded, trace?) ← Runtime.Trace.prepare {loaded with terminal} parsed words start
        let result ← match trace? with
          | none => dispatch scope loaded parsed args words
          | some session => do
            let events ← IO.mkRef #[]
            let since ← IO.monoMsNow
            let result ← dispatch scope loaded parsed args words (fun ev => events.modify (·.push ev))
            Runtime.Trace.finish loaded session result since (← events.get).toList
        Progress.emit loaded.config result

end Vnpm.CLI
