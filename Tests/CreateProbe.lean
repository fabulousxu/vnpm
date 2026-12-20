import Vnpm.Package.Init.Create
import Lean.Data.Json

namespace Tests.CreateProbe

def check (text : String) : Lean.Json := Id.run do
  let .ok (.arr items) := Lean.Json.parse text | return .null
  let flag :: .str name :: args := items.toList | return .null
  let .ok privacy := Lean.fromJson? (α := Option Bool) flag | return .null
  let .ok tail := Lean.fromJson? (α := List String) (.arr args.toArray) | return .null
  match Vnpm.Package.Init.Create.plan ⟨"/project", "/home/test"⟩ name tail privacy with
  | .error err => return Lean.toJson ["error", err.code, err.message]
  | .ok plan => return .arr #[Lean.toJson plan.argv, Lean.toJson plan.initPrivate]

end Tests.CreateProbe
