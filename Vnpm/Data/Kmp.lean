namespace Vnpm.Kmp

/-- Entry n-1 stores the longest proper border length of the first n
    code units. Only positive matched lengths need a failure link. -/
def fallback (table : Array Nat) (n : Nat) : Nat :=
  table[n-1]?.getD 0

/-- Advance on one code unit, including the case of a full prior match.
    The guard also gives total behavior on a malformed private table. -/
def advance (pat table : Array Nat) (k x : Nat) : Nat :=
  if pat[k]? = some x then k + 1
  else if fallback table k < k then advance pat table (fallback table k) x
  else 0
termination_by k

def extend (pat : Array Nat) (table : Array Nat) (x : Nat) : Array Nat :=
  let border := fallback table table.size
  table.push (advance pat table border x)

/-- A one-unit prefix has no nonempty proper border. Extend its table
    by scanning the remaining units with the same transition function. -/
def build (pat : Array Nat) (rest : List Nat) : Array Nat :=
  rest.foldl (extend pat) #[0]

def longest (word text : List Nat) : List Nat :=
  match word with
  | [] => []
  | head :: rest =>
    let pat := (head :: rest).toArray
    let table := build pat rest
    (head :: rest).take (text.foldl (advance pat table) 0)

end Vnpm.Kmp
