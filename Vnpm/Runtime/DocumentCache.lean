import Vnpm.Api.ArbPackumentCache

namespace Vnpm.Runtime.DocumentCache

open Api.ArbPackumentCache

/-- Most recently used first. Keep only keys and the upstream size estimate,
    never a second reference to a potentially large metadata document. -/
structure Slot where
  key : String
  weight : Nat
  deriving BEq, Repr

def estimate (bytes : Nat) : Nat :=
  if bytes < small then Band.double.weight bytes else Band.estimate.weight bytes

def admissible (heap bytes : Nat) : Bool :=
  0 < bytes && bytes < large && estimate bytes ≤ ceiling heap

def touch (order : List Slot) (key : String) : List Slot :=
  let (found, rest) := order.partition (·.key == key)
  found ++ rest

/-- Stop at the first overflow. Skipping an older heavy item while retaining
    even older small items would incorrectly change LRU into a size policy. -/
def fit (capacity : Nat) : List Slot → List Slot × List Slot
  | [] => ([], [])
  | s :: rest =>
    if s.weight ≤ capacity then
      let (kept, dropped) := fit (capacity - s.weight) rest
      (s :: kept, dropped)
    else ([], s :: rest)

structure Change where
  order : List Slot
  removed : List String
  insert : Bool
  deriving BEq, Repr

/-- Replacement disposes the previous value even if the new document will
    not fit. Evictions are reported in oldest-first order. -/
def plan (heap : Nat) (order : List Slot) (key : String) (bytes : Nat) : Change :=
  let (prior, others) := order.partition (·.key == key)
  let put := admissible heap bytes
  let next := if put then ⟨key, estimate bytes⟩ :: others else others
  let (kept, dropped) := fit (budget heap) next
  ⟨kept, (prior ++ dropped.reverse).map Slot.key, put⟩

end Vnpm.Runtime.DocumentCache
