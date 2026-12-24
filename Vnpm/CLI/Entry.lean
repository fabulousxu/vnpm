import Vnpm.CLI.Dispatch
import Vnpm.CLI.Progress
import Vnpm.Runtime.Trace

namespace Vnpm.CLI

def entry (args : List String) : IO UInt32 := do
  let start ← IO.monoMsNow
  match Argv.parseTraced args with
  | .error msg => (Result.configError msg).emit
  | .ok (parsed, words) =>
    match ← Runtime.load (← Runtime.context) parsed with
    | .error msg => (Result.configError msg).emit
    | .ok loaded =>
      let cfg := loaded.config
      Runtime.Progress.run cfg.showProgress ((cfg.get "unicode").any Config.Value.truthy) fun terminal => do
        let (loaded, trace?) ← Runtime.Trace.prepare {loaded with terminal} parsed words start
        let result ← match trace? with
          | none => dispatch loaded parsed args
          | some session => do
            let timers ← IO.mkRef #[]
            let since ← IO.monoMsNow
            let result ← dispatch loaded parsed args (fun key a b =>
              timers.modify (·.push (Trace.timed key a b)))
            Runtime.Trace.finish loaded session result since (← timers.get).toList
        Progress.emit loaded.config result

end Vnpm.CLI
