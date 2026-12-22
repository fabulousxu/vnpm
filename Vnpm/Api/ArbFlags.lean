import Vnpm.Api.Protocol
import Vnpm.Graph.Flags

namespace Vnpm.Api.ArbFlags
open Graph

inductive Bit where
  | extraneous | dev | optional | devOptional | peer
  deriving Repr, DecidableEq

def Bit.name : Bit → String
  | .extraneous => "extraneous"
  | .dev => "dev"
  | .optional => "optional"
  | .devOptional => "devOptional"
  | .peer => "peer"

def Bit.get (flags : Flags) : Bit → Bool
  | .extraneous => flags.extraneous
  | .dev => flags.dev
  | .optional => flags.optional
  | .devOptional => flags.devOptional
  | .peer => flags.peer

def edgeOrder : List Bit := [.extraneous,.dev,.optional,.devOptional,.peer]
def linkOrder : List Bit := [.dev,.optional,.devOptional,.peer,.extraneous]
def overlap : List Bit := [.dev,.optional]

/-- A previously true destination bit can only be cleared. Read these
    source bits in order, before testing the type of the edge. -/
def sources : Bit → List Bit
  | .devOptional => .devOptional :: overlap
  | b => [b]

structure Role where
  peer : Bool
  optional : Bool
  dev : Bool
  deriving Repr, DecidableEq

def role (k : Kind) : Role := ⟨k.isPeer,k.isOptional,k == .dev⟩

def preserves (r : Role) : Bit → Bool
  | .extraneous => r.peer && r.optional
  | .dev => r.dev
  | .optional => r.optional
  | .devOptional => r.dev || r.optional
  | .peer => r.peer

def clear (src dst : Flags) (r : Role) (bit : Bit) : Bool :=
  bit.get dst && !(sources bit).any (Bit.get src) && !preserves r bit

def resulting (src dst : Flags) (r : Role) (bit : Bit) : Bool :=
  bit.get dst && !clear src dst r bit

def roles : List Role :=
  [false,true].flatMap fun dev =>
    [false,true].flatMap fun optional =>
      [false,true].map fun peer => ⟨peer,optional,dev⟩

def keys (fields : List Bit) := Json.arr (fields.map fun b => .str b.name)

def rule (b : Bit) := Json.arr [
  .str b.name, keys (sources b), .arr (roles.map fun r => .bool (preserves r b))]

def rules : Json := .obj [
  ("edge",.arr (edgeOrder.map rule)),("link",keys linkOrder),
  ("parent",.str Bit.extraneous.name),("mixed",.str Bit.devOptional.name),("trim",keys overlap)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbFlags
