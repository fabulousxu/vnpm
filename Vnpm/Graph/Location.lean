import Vnpm.Config.Paths

namespace Vnpm.Graph.Location

/-- Locations are POSIX paths relative to the project. The root has location "". -/
def join (parent child : String) : String :=
  if parent.isEmpty then child else parent ++ "/" ++ child

def dependency (parent name : String) : String :=
  join parent ("node_modules/" ++ name)

/-- Legacy lock resolution examines every directory up to and including root.
    Modern graph resolution passes a chain of actual package ancestors instead. -/
def directories (location : String) : List String :=
  ((location.splitOn "/").filter (!·.isEmpty)).foldl (fun paths component =>
    join (paths.headD "") component :: paths) [""]

def first? {α : Type} (lookup : String → Option α) : List String → Option (String × α)
  | [] => none
  | loc :: ancestors =>
    match lookup loc with
    | some value => some (loc, value)
    | none => first? lookup ancestors

def resolve? {α : Type} (lookup : String → Option α) (parents : List String) (name : String) :
    Option (String × α) :=
  first? lookup (parents.map (dependency · name))

end Vnpm.Graph.Location
