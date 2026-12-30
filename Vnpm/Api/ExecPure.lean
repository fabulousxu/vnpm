import Vnpm.Api.ExecCache
import Vnpm.Api.TreeOptions
import Vnpm.Api.ExecSearch
import Vnpm.Api.ExecLookup
import Vnpm.Api.ExecPolicy
import Vnpm.Api.ExecRun

namespace Vnpm.Api.ExecPure

def request (data : Json) := (ExecMatch.parse data).map ExecMatch.describe

/-- Pure projections that must complete before observable JS callbacks. -/
def select : String → Option (Json → Result)
  | "exec.options" => some TreeOptions.prepare
  | "exec.bin" => some ExecLookup.choose
  | "exec.request" => some request
  | "exec.initial" => some ExecSearch.initial
  | "exec.add" => some ExecCache.addition
  | "exec.lookup" => some ExecSearch.lookup
  | "exec.find" => some ExecMatch.choose
  | "exec.scan" => some ExecMatch.scan
  | "exec.test" => some ExecMatch.test
  | "exec.required" => some ExecPolicy.start
  | "exec.plan" => some ExecRun.plan
  | "exec.prompt" => some ExecRun.prompt
  | _ => none

def dispatch (method : String) (data : Json) : Result :=
  match select method with
  | some run => run data
  | none => .error unknown

end Vnpm.Api.ExecPure
