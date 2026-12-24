import Vnpm.Config.Redact
import Vnpm.Config.Layers
import Vnpm.Data.Json
import Vnpm.Registry.ReleaseTime

namespace Vnpm.Config

def Layer.keys (layer : Layer) : List String :=
  (layer.bindings.reverse.map Prod.fst).eraseDups

def Layer.asJson (layer : Layer) (key : String) (src : Source) : Json :=
  let vals : List Value := layer.bindings.filterMap fun (k, v) => if k == key then some v else none
  match vals with
  | [] => .null
  | [.undefined] => if (kinds.lookup key).any Kind.multiple then .arr [.null] else .null
  | [.null] => if src == .cli && (kinds.lookup key).any Kind.multiple then .arr [.null] else .null
  | [.text s] =>
    if key == "before" then
      ((Registry.ReleaseTime.millis s).map fun ms => Json.str (Registry.ReleaseTime.iso ms)).getD .null
    else if (kinds.lookup key).any Kind.multiple then .arr [.str s] else .str s
  | [.emptyList] => .arr []
  | [.sequence xs] => .arr (Value.jsonItems xs)
  | [.record _ xs] => .obj xs
  | [v] =>
    if [.builtin, .global, .user, .project].contains src then v.json
    else if (kinds.lookup key).any Kind.multiple then .arr [v.json] else v.json
  | _ => .arr ((vals.reverse.filter (· != .emptyList)).map Value.json)

def Layers.render (cfg : Layers) (key : String) : String :=
  match cfg.get key with
  | none => "undefined"
  | some value =>
    if value == .null && (cfg.read .cli key).isNone then "null"
    else if (kinds.lookup key).any Kind.multiple then
      String.intercalate "," ((cfg.values key).map fun v => if v == .null || v == .undefined then "" else v.render)
    else value.render

def Layers.privateField (cfg : Layers) (key : String) : Bool :=
  protectedKey key || (cfg.values key).any fun v =>
    let text := match v with
      | .record .. | .sequence _ => v.json.render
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
  .obj <| cfg.publicKeys.filterMap fun k => do
    let (src, _) ← cfg.find k
    return (k, (cfg.atSource src).asJson k src)

def sortKeys (keys : List String) : List String :=
  let order := fun (s : String) => if s.startsWith "_" then "0" ++ s else
    if s.startsWith "/" || s.startsWith "@" then "1" ++ s else "2" ++ s.toLower
  keys.mergeSort fun a b => order a <= order b

end Vnpm.Config
