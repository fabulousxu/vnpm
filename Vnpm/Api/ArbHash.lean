import Vnpm.Api.Protocol
import Vnpm.Graph.Extension

namespace Vnpm.Api.ArbHash

def input (format : Json) (body : ByteArray) : Except Error ByteArray :=
  match format with
  | .str tag => .ok (Graph.Extension.payload tag body)
  | _ => .error invalid

end Vnpm.Api.ArbHash
