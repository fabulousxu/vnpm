namespace Vnpm.RunSort

variable {α : Type}

/-- Look for the end of a prefix starting at the nearest edge. A backwards
    traversal has reversed inputs and keeps the original midpoint convention. -/
private def refineEdge (back : Bool) (p : α → Bool) (xs : Array α) (lo hi : Nat) : Nat :=
  if lo < hi then
    let i := (lo + hi - (if back then 1 else 0)) / 2
    if xs[i]?.any p then refineEdge back p xs (i + 1) hi
    else refineEdge back p xs lo i
  else lo
termination_by hi - lo
decreasing_by all_goals split <;> omega

private def edgeSearch (back : Bool) (p : α → Bool) (xs : Array α) (lo probe : Nat) : Nat :=
  if probe < xs.size && xs[probe]?.any p then edgeSearch back p xs (probe + 1) (2 * probe + 1)
  else refineEdge back p xs lo (min probe xs.size)
termination_by xs.size - probe
decreasing_by simp_all; omega

def gallop (back : Bool) (p : α → Bool) (items : List α) : Nat :=
  if items.head?.any p then edgeSearch back p items.toArray 1 1 else 0

inductive Phase
  | single (wonLeft wonRight : Nat)
  | first
  | second (won : Nat)

structure Chunk where
  left : Nat
  right : Nat
  rightFirst : Bool
  threshold : Nat
  phase : Phase
  progress : left > 0 ∨ right > 0

/-- Repeated wins on one side switch to exponential search. A block
    also consumes one item from the opposite list, even for a tie. -/
def chunk (lt : α → α → Bool) (back : Bool) (threshold : Nat) (phase : Phase)
    (x : α) (xs : List α) (y : α) (ys : List α) : Chunk :=
  match phase with
  | .single l r =>
    if lt y x then
      ⟨0, 1, true, threshold, if r + 1 ≥ threshold then .first else .single 0 (r+1), by decide⟩
    else
      ⟨1, 0, false, threshold, if l + 1 ≥ threshold then .first else .single (l+1) 0, by decide⟩
  | .first =>
    -- In both directions search the original left run first.
    if back then
      let n := gallop true (fun v => lt v x) (y :: ys)
      ⟨1, n, true, threshold, .second n, Or.inl (by decide)⟩
    else
      let n := gallop false (fun v => !(lt y v)) (x :: xs)
      ⟨n, 1, false, threshold, .second n, Or.inr (by decide)⟩
  | .second won =>
    let n := if back then gallop true (fun v => !(lt y v)) (x :: xs)
             else gallop false (fun v => lt v x) (y :: ys)
    let continueRun := won ≥ 7 || n ≥ 7
    let next := if continueRun then max 1 (threshold-1) else threshold+1
    let mode := if continueRun then Phase.first else Phase.single 0 0
    if back then ⟨n, 1, false, next, mode, Or.inr (by decide)⟩
    else ⟨1, n, true, next, mode, Or.inl (by decide)⟩

def Chunk.items (c : Chunk) (a b : List α) :=
  if c.rightFirst then b.take c.right ++ a.take c.left
  else a.take c.left ++ b.take c.right

def loop (lt : α → α → Bool) (back : Bool) (threshold : Nat) (phase : Phase)
    (out : Array α) (a b : List α) : List α × Nat :=
  match a, b with
  | [], _ => (out.toList ++ b, threshold)
  | _, [] => (out.toList ++ a, threshold)
  | [x], _ => (out.toList ++ b ++ [x], threshold)
  | x :: w :: xs, y :: ys =>
    let c := chunk lt back threshold phase x (w :: xs) y ys
    let out' := out ++ (c.items (x :: w :: xs) (y :: ys)).toArray
    let left := (x :: w :: xs).drop c.left
    let right := (y :: ys).drop c.right
    -- Finish the merge before changing the threshold for future runs.
    let next := if left.tail.isEmpty || right.isEmpty then threshold else c.threshold
    loop lt back next c.phase out' left right
termination_by a.length + b.length
decreasing_by
  have := c.progress
  dsimp [c] at this
  simp only [List.length_drop, List.length_cons]
  omega

/-- The first right item precedes the left run after edge trimming. -/
def forward (lt : α → α → Bool) (back : Bool) (threshold : Nat) (a b : List α) : List α × Nat :=
  match b with
  | [] => (a, threshold)
  | y :: ys => loop lt back threshold (.single 0 0) #[y] a ys

def segment (lt : α → α → Bool) (threshold : Nat) (a b : List α) : List α × Nat :=
  if a.length ≤ b.length then forward lt false threshold a b
  else
    let r := forward (fun x y => lt y x) true threshold b.reverse a.reverse
    (r.1.reverse, r.2)

def combine (lt : α → α → Bool) (threshold : Nat) (a b : List α) : List α × Nat := Id.run do
  let some y := b.head? | return (a, threshold)
  let k := gallop false (fun x => !(lt y x)) a
  let some last := (a.drop k).getLast? | return (a ++ b, threshold)
  let n := b.length - gallop true (fun x => !(lt x last)) b.reverse
  if n == 0 then return (a ++ b, threshold)
  let joined := segment lt threshold (a.drop k) (b.take n)
  return (a.take k ++ joined.1 ++ b.drop n, joined.2)

end Vnpm.RunSort
