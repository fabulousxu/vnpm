import Vnpm.CLI.Branch
import Vnpm.Data.Inspect

namespace Vnpm.CLI.KeyValues

def line (color : Bool) (key text : String) :=
  paint color "36" "39" key ++ ": " ++ paint color "32" "39" text

/-- Preserve zero, false and the empty string. Missing and null fields
    have no line in the human-readable representation. -/
def render (color : Bool) (fields : Json.Fields) : String :=
  String.intercalate "\n" (fields.filterMap fun (key,value) =>
    if value == .null then none else some (line color key (Inspect.asString value)))

end Vnpm.CLI.KeyValues
