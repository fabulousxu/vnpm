import Vnpm.Commands.Completion
import Vnpm.Resolver.Requirements

namespace Vnpm.Completion.Deep

open Graph

def limit (cursor : Cursor) (cfg : Config.Layers) : Config.Value :=
  let options := (cursor.prior.foldlM CLI.Argv.step {}).toOption.map (·.finish.options)
  let requested := (options.bind (·.lookup "depth")).bind fun
    | .text value => Config.Numeric.parse? value
    | other => some other
  requested.getD ((cfg.get "depth").getD .null)

/-- installed-deep compares node.depth - 1 to the flattened depth. A
root of a global package or a workspace starts at depth zero. -/
def visible (bound : Config.Value) (depth : Nat) : Bool :=
  match bound with
  | .infinity => true
  | .negativeInfinity => false
  | .number n => !Decimal.lt n (.fromInt ((depth : Int) - 1))
  | _ => depth ≤ 1

structure Entry where
  depth : Nat
  name : String
  key : Collate.Key
  deriving Repr, BEq

def entry? (tree : Tree) (bound : Config.Value) (node : Node) : Option Entry :=
  if node.isRoot then none else
    let depth := Resolver.depth tree node
    if visible bound depth then some ⟨depth, node.name, Collate.key node.name⟩ else none

def before (a b : Entry) : Bool :=
  if a.depth == b.depth then Collate.le a.key b.key else a.depth < b.depth

def names (tree : Tree) (bound : Config.Value) : List String :=
  (((tree.all.filterMap (entry? tree bound)).mergeSort before).map Entry.name)

/-- Global suggestions in a local invocation are distinct array values in
the upstream Set. Joining them produces commas. Asking for a nonempty
prefix invokes startsWith on an array, so the provider returns no output. -/
def combine (global : Bool) (fragment : String) (globals locals : List String) : List String :=
  if global then globals.eraseDups
  else if !fragment.isEmpty && !globals.isEmpty then []
  else globals.map (· ++ ",-g") ++ locals.eraseDups

end Vnpm.Completion.Deep
