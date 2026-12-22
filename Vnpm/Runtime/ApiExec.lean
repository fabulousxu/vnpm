import Vnpm.Api.ExecPolicy
import Vnpm.Api.ExecRun
import Vnpm.Runtime.Script
import Vnpm.Runtime.Review

namespace Vnpm.Runtime.ApiExec

open Vnpm.Api ExecPolicy

def review (data : Json) : IO Result := do
  let .ok items := candidates data | return .error invalid
  let mut rows := []
  for i in items do
    let events ← if i.source.path.isEmpty then
        pure (Lifecycle.Review.enumerate i.pkg i.registry false .missing)
      else Review.detect i.pkg i.source.path i.registry
    if let some line := row i events then rows := line :: rows
  return finish rows.reverse

def manifest : Json → IO Result
  | .str path => do
    if !path.startsWith '/' || path.contains '\x00' then return .error invalid
    let pkg ← Script.load {} path
    return .ok (pkg.toOption.getD (.obj []))
  | _ => pure (.error invalid)

end Vnpm.Runtime.ApiExec
