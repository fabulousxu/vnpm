import Vnpm.Config.Validation

namespace Vnpm.Config.CliInput

/-- nopt applies its unknown-option type list before config learns
    the expanded key. Only these three JSON literals are converted. -/
def literal : Value → Value
  | .text "true" => .flag true
  | .text "false" => .flag false
  | .text "null" => .null
  | v => v

/-- Entries use the same reverse order as CLI bindings. A single text
    value for an array option is split by parse-field. An actual array
    is mapped elementwise for a list, and left intact for a scalar. -/
def values (ctx : Context) (key : String) (raw : List Value) : List Value × Bool :=
  let multiple := (kinds.lookup key).any Kind.multiple
  match raw.map literal with
  | [] => ([],false)
  | [.text s] =>
    let items := environmentItems key s
    (items.reverse.map (fun item => field ctx key (.text item)),false)
  | [other] => ([other],multiple)
  | group =>
    let parsed := if multiple then group.map (field ctx key) else group
    ([.sequence (parsed.reverse.map Value.slot)],false)

/-- Two declared names can assign the same property. JS updates its
    value without changing its first position. -/
def assignments (env : Environment) (names : List String) : Json.Fields :=
  orderedAssignments (names.map fun name => (interpolate env name, .str name))

def group (ctx : Context) (raw : Bindings) (clean : Layer) (key name : String) :
    Bindings × List String :=
  if (kinds.lookup name).isSome then
    (clean.bindings.filter (·.1 == name),[])
  else
    let args := raw.filterMap fun (k,v) => if k == name then some v else none
    let (items,scalar) := values ctx key args
    (items.map (key,·), if scalar then [key] else [])

/-- Validation has already handled known options and recorded errors.
    For an unknown name the original values are needed: applying field
    again to a previously expanded value would interpolate it twice. -/
def expand (ctx : Context) (raw : Bindings) (clean : Layer) : Layer :=
  let names := clean.keys
  if names.all (fun k => (kinds.lookup k).isSome) then clean else
  let groups := (assignments ctx.env names).reverse.filterMap fun (key,entry) => do
    let name ← entry.string?
    return group ctx raw clean key name
  {clean with bindings := groups.flatMap Prod.fst, declaredKeys := some names
              scalarLists := groups.flatMap Prod.snd}

end Vnpm.Config.CliInput
