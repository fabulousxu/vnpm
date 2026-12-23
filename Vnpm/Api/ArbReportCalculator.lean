import Vnpm.Api.ArbReportCache
import Vnpm.Api.ArbConstructor

namespace Vnpm.Api.ArbReportCalculator
open Audit

inductive Step where
  | memo | disk | document | load | save | finish
  deriving Repr, BEq, DecidableEq

def Step.text : Step → String
  | .memo => "memo"
  | .disk => "cache:get"
  | .document => "packument"
  | .load => "load"
  | .save => "cache:put"
  | .finish => "finish"

/-- Reads start in this order and join before load. A cache hit returns
    the existing promise or value and must not start another timer. -/
def start (hit : Bool) : List Step := if hit then [.memo] else [.disk,.document,.load]
def finish (updated : Bool) : List Step := if updated then [.save,.finish] else [.finish]

def timer (key : String) (op : Step) := "metavuln:" ++ op.text ++ ":" ++ key
def steps (ops : List Step) : Json := .arr (ops.map (Json.str ∘ Step.text))

def plan : Json → Result
  | .null => .ok (.obj [("cache",ArbConstructor.rules.get "cache"),
                     ("calculate",.str "metavuln:calculate:")])
  | .arr [.str "start",.bool hit] => .ok (steps (start hit))
  | .arr [.str "finish",.bool changed] => .ok (steps (finish changed))
  | .arr [.str "times",.str name,.str source,.str id] =>
    let key := Advisory.cacheKey name source
    let row := Advisory.cacheKey name id
    .ok (.obj [("load",.str (timer key .load)),
      ("read",.str (timer row .disk)),("write",.str (timer row .save)),
      ("document",.str (timer name .document))])
  | _ => .error invalid

end Vnpm.Api.ArbReportCalculator
