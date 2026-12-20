import Vnpm.Data.Json

namespace Vnpm.Json

/-- Replace an existing field in place, or append a previously absent field. -/
def set (data : Json) (key : String) (value : Json) : Json :=
  .obj (put key value data.fields)

def erase (data : Json) (key : String) : Json :=
  .obj (data.fields.filter (·.1 != key))

def assign (data : Json) (key : String) (value : Option Json) : Json :=
  match value with
  | some item => data.set key item
  | none => data.erase key

def setIfMissing (data : Json) (key : String) (value : Json) : Json :=
  if (data.get? key).isSome then data else data.set key value

end Vnpm.Json
