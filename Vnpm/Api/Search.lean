import Vnpm.Api.Stream
import Vnpm.Registry.Search

namespace Vnpm.Api.Search

open Request

def number (value : Decimal) := Value.literal (.num value)

/-- An own property set to undefined suppresses the default. The slot is
    resolved in the caller, retaining the JS URLSearchParams coercions. -/
def option (present : List String) (key : String) (fallback : Decimal) :=
  if present.contains key then Value.option key else number fallback

def fields (present : List String) (sort : String) : List (String × Value) :=
  [("text",.argument 0),("size",option present "limit" 20),("from",option present "from" 0)] ++
  Registry.Search.scoring sort number (option present)

def request (present : List String) (sort : String) (detailed : Bool) : Plan :=
  let values := (fields present sort).map fun (key,v) => Json.arr [.str key,v.json]
  {path := "/-/v1/search", options := 1, reply := .search detailed, query := some (.arr values)}

def plan : Json → Result
  | .arr [.arr keys,.str sort,.bool detailed] =>
    if keys.all (·.string?.isSome) then
      .ok (request (keys.filterMap Json.string?) sort detailed).json
    else .error invalid
  | _ => .error invalid

end Vnpm.Api.Search
