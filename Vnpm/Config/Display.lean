import Vnpm.Config.Redact
import Vnpm.Config.Layers
import Vnpm.Data.Json
import Vnpm.Data.Collate
import Vnpm.Registry.ReleaseTime

namespace Vnpm.Config

def Layer.keys (layer : Layer) : List String :=
  (layer.bindings.reverse.map Prod.fst).eraseDups

/-- CLI and environment options represent lists as repeated bindings.
    File arrays are explicit sequences, distinct from a scalar null. -/
def repeatedList (src : Source) (key : String) : Bool :=
  (src == .cli || src == .env) && (kinds.lookup key).any Kind.multiple

def Layer.asJson (layer : Layer) (key : String) (src : Source) : Json :=
  let vals : List Value := layer.bindings.filterMap fun (k, v) => if k == key then some v else none
  match vals with
  | [] => .null
  | [.undefined] => if (kinds.lookup key).any Kind.multiple then .arr [.null] else .null
  | [.null] => if repeatedList src key && !layer.scalarList src key then .arr [.null] else .null
  | [.text s] =>
    if key == "before" then
      ((Registry.ReleaseTime.millis s).map fun ms => Json.str (Registry.ReleaseTime.iso ms)).getD .null
    else if (kinds.lookup key).any Kind.multiple then .arr [.str s] else .str s
  | [.emptyList] => .arr []
  | [.sequence xs] => .arr (Value.jsonItems xs)
  | [.indexed xs] => .arr (Value.jsonItems (xs.map ArrayItem.slot))
  | [.record _ xs] => .obj xs
  | [v] =>
    if [.builtin, .global, .user, .project].contains src || layer.scalarList src key then v.json
    else if (kinds.lookup key).any Kind.multiple then .arr [v.json] else v.json
  | _ => .arr ((vals.reverse.filter (· != .emptyList)).map Value.json)

def Layers.render (cfg : Layers) (key : String) : String :=
  match cfg.find key with
  | none => "undefined"
  | some (src,value) =>
    if value == .null && (!repeatedList src key || (cfg.atSource src).scalarList src key) then "null"
    else if (kinds.lookup key).any Kind.multiple then
      String.intercalate "," ((cfg.values key).map fun v => if v == .null || v == .undefined then "" else v.render)
    else value.render

def Layers.privateField (cfg : Layers) (key : String) : Bool :=
  protectedKey key || (cfg.values key).any fun v =>
    let text := match v with
      | .record .. | .sequence _ | .indexed _ => v.json.render
      | _ => v.render
    redact text != text

def Layers.readFailure (cfg : Layers) (key : String) : Bool :=
  cfg.privateField key || (cfg.get key).any Value.noPrimitive ||
    (cfg.values key).any Value.noPrimitive

def Layers.getLines (cfg : Layers) (keys : List String) : Except String (List String) :=
  match keys.find? cfg.readFailure with
  | some key => .error key
  | none => .ok (keys.map fun k =>
    (if keys.length > 1 then k ++ "=" else "") ++ cfg.render k)

def undefinedField (key : String) (value : Option Value) : Bool :=
  value == some .undefined && !(kinds.lookup key).any Kind.multiple

def Layers.publicKeys (cfg : Layers) : List String :=
  let keys := priority.flatMap fun src => (cfg.atSource src).keys
  keys.eraseDups.filter (fun key => !cfg.privateField key && !undefinedField key (cfg.get key))

def Layers.publicJson (cfg : Layers) : Json :=
  Json.object <| cfg.publicKeys.filterMap fun k => do
    let (src, _) ← cfg.find k
    return (k, (cfg.atSource src).asJson k src)

/-- English ordering for printable ASCII. Non-ASCII inputs are ranked
    with the node runtime's ICU tables before formatting. -/
def sortKeys (keys : List String) : List String := Collate.sortBy keys id

end Vnpm.Config
