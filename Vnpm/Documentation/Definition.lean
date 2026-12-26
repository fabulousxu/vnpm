import Vnpm.Api.ConfigHelp

namespace Vnpm.Documentation

/-- A definition after npm has supplied its default and type descriptions.
    The table key `ref` can differ from the option name printed in Markdown. -/
structure Definition where
  ref : String
  key : String
  description : String
  defaultDescription : String
  typeDescription : String
  deprecated : String := ""
  exclusive : List String := []
  envExport : Bool := true
  flatten : Bool := false
  deriving Repr, BEq, Inhabited

/-- Share the formatter used by @npmcli/config's Definition.describe().
    The pinned table has nonempty exclusive lists only. An empty list
    represents an absent field. Preserve the formatter's trailing lines. -/
def Definition.describe (d : Definition) (columns : Option Nat := none) : String :=
  let warning := if d.deprecated.isEmpty then none else some d.deprecated
  let excludes := if d.exclusive.isEmpty then none else some (String.intercalate "`, `" d.exclusive)
  Api.ConfigHelp.render (columns.getD 80) d.key d.defaultDescription d.typeDescription
    d.description warning excludes d.envExport

end Vnpm.Documentation
