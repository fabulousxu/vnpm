import Vnpm.Data.RunMerge

namespace Vnpm.RunSort

variable {α : Type} (lt : α → α → Bool)

/-- The front may be reversed only when every step is strictly decreasing. -/
private def span (reverse : Bool) (prev : α) : List α → Nat
  | [] => 0
  | x :: xs => if lt x prev == reverse then 1 + span reverse x xs else 0

def initial : List α → Bool × Nat
  | [] => (false, 0)
  | [_] => (false, 1)
  | x :: y :: rest =>
    let backwards := lt y x
    (backwards, 2 + span lt backwards y rest)

/-- Insert after equal keys. The exact comparisons matter when numeric
    prerelease identifiers lose precision in JavaScript. -/
def locate (xs : Array α) (pivot : α) (left right : Nat) : Nat :=
  if left < right then
    let mid := (left + right) / 2
    match xs[mid]? with
    | none => left
    | some item =>
      if lt pivot item then locate xs pivot left mid
      else locate xs pivot (mid + 1) right
  else left
termination_by right - left

def insert (xs : List α) (pivot : α) :=
  xs.insertIdx (min (locate lt xs.toArray pivot 0 xs.length) xs.length) pivot

def short (xs : List α) : List α :=
  let run := initial lt xs
  let front := xs.take run.2
  (xs.drop run.2).foldl (insert lt) (if run.1 then front.reverse else front)

def minRun (n : Nat) (odd := false) : Nat :=
  if n < 64 then n + odd.toNat
  else minRun (n / 2) (odd || n % 2 != 0)
termination_by n

/-- Newest run first. Check both triples that a merge may have changed. -/
def breaks (a b : List α) : List (List α) → Bool
  | [] => false
  | [c] => c.length ≤ b.length + a.length
  | c :: d :: _ => c.length ≤ b.length + a.length || d.length ≤ c.length + b.length

def collapse (force : Bool) (threshold : Nat) (runs : List (List α)) : List (List α) × Nat :=
  match runs with
  | [] => ([], threshold)
  | [a] => ([a], threshold)
  | a :: b :: tail =>
    if force || breaks a b tail || b.length ≤ a.length then
      match tail with
      | [] =>
        let joined := combine lt threshold b a
        ([joined.1], joined.2)
      | c :: rest =>
        if (force || breaks a b (c :: rest)) && c.length < a.length then
          let joined := combine lt threshold c b
          collapse force joined.2 (a :: joined.1 :: rest)
        else
          let joined := combine lt threshold b a
          collapse force joined.2 (joined.1 :: c :: rest)
    else (a :: b :: tail, threshold)
termination_by runs.length

def gather (size threshold : Nat) (runs : List (List α)) (items : List α) : List α :=
  match items with
  | [] => (collapse lt true threshold runs).1.flatten
  | x :: xs =>
    let n := max 1 (max size (initial lt (x :: xs)).2)
    let run := short lt ((x :: xs).take n)
    let stack := collapse lt false threshold (run :: runs)
    gather size stack.2 stack.1 ((x :: xs).drop n)
termination_by items.length
decreasing_by simp; omega

def order (xs : List α) : List α :=
  if xs.length < 64 then short lt xs
  else gather lt (minRun xs.length) 7 [] xs

end Vnpm.RunSort
