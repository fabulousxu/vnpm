import Std.Data.String.ToNat
import Vnpm.Documentation.Definition
import Vnpm.Proofs.ApiConfigHelp
import Vnpm.Proofs.Utf16Prefix

namespace Vnpm.Documentation.Definition

open Api Api.ConfigHelp

/-- The width counted by the renderer is exactly the length of the
    UTF-16 encoding, including supplementary characters. -/
theorem utf16_width (s : String) : units s = (Utf16.units s).length := by
  rw [Utf16.units_length]
  unfold units Utf16.length
  rw [String.foldl_eq_foldl_toList]
  congr 1
  funext n c
  split <;> split <;> omega

theorem narrow_description (d : Definition) (n : Nat) (h : n ≤ 20) :
    d.describe (some n) = d.describe (some 20) := by
  simp only [describe, render, Option.getD_some, narrow n h, narrow 20 (by decide)]

theorem wide_description (d : Definition) (n : Nat) (h : 80 ≤ n) :
    d.describe (some n) = d.describe := by
  simp only [describe, render, Option.getD_some, Option.getD_none, wide n h, wide 80 (by decide)]

/-- Every successful workspace response for the definition agrees with
    the Markdown renderer, including the absence of optional fields.
    The recursive JSON equality instance used to reject malformed frames
    is opaque, so this theorem does not assert protocol acceptance. -/
theorem describe_api (d : Definition) (columns : Option Nat) (value : Json)
    (run : plan (.arr [.str (toString (columns.getD 80)), .str d.key,
      .str d.defaultDescription, .str d.typeDescription, .str d.description,
      if d.deprecated.isEmpty then .null else .str d.deprecated,
      if d.exclusive.isEmpty then .null else .str (String.intercalate "`, `" d.exclusive),
      .bool d.envExport]) = .ok value) : value = .str (d.describe columns) := by
  cases hd : d.deprecated.isEmpty <;> cases hx : d.exclusive.isEmpty <;>
    simp [plan, describe, hd, hx, Json.string?] at run ⊢
  all_goals try split at run
  all_goals first | contradiction | exact (Except.ok.inj run).symm

private def advance (cols : Nat) (state : Bool × List String) (chunk : String) :=
  let (code, acc) := state
  let (next, result) := block cols code chunk
  (next, result :: acc)

private theorem append_prior (cols : Nat) (chunks : List String) (code : Bool) (acc : List String) :
    (chunks.foldl (advance cols) (code,acc)).2 =
      (chunks.foldl (advance cols) (code,[])).2 ++ acc := by
  induction chunks generalizing code acc with
  | nil => simp
  | cons b bs ih =>
    have step (prior : List String) : advance cols (code,prior) b =
        ((block cols code b).1, (block cols code b).2 :: prior) := rfl
    rw [List.foldl_cons, List.foldl_cons, step, step, ih _ (_ :: acc), ih _ [_]]
    simp

/-- A fenced span can contain entire blank-line-separated blocks.
    Preserve all of them verbatim and resume normal wrapping afterwards. -/
theorem fenced_span (cols : Nat) (text opening closing : String) (left middle right : List String)
    (chunks : text.splitOn "\n\n" = left ++ opening :: (middle ++ closing :: right))
    (starts : opening.startsWith "```" = true) (continues : opening.endsWith "```" = false)
    (inside : ∀ b ∈ middle, b.endsWith "```" = false)
    (ends : closing.endsWith "```" = true) :
    let rendered := fun (xs : List String) => (xs.foldl (fun (code, acc) b =>
      let (next, result) := block cols code b
      (next, result :: acc)) (false, [])).2.reverse
    format cols text = String.intercalate "\n\n"
      (rendered left ++ opening :: (middle ++ closing :: rendered right)) := by
  let renderChunks := fun (xs : List String) => (xs.foldl (advance cols) (false,[])).2.reverse
  change String.intercalate "\n\n" (renderChunks (text.splitOn "\n\n")) =
    String.intercalate "\n\n" (renderChunks left ++ opening :: (middle ++ closing :: renderChunks right))
  unfold renderChunks
  rw [chunks, List.foldl_append, List.foldl_cons, List.foldl_append, List.foldl_cons]
  cases left.foldl (advance cols) (false,[]) with
  | mk code acc =>
    have openBlock : advance cols (code,acc) opening = (true,opening :: acc) := by
      simp [advance, block, starts, continues]
    have keep : middle.foldl (advance cols) (true, opening :: acc) =
        (true, middle.reverse ++ opening :: acc) := until_end cols middle _ inside
    have closeBlock (prior : List String) :
        advance cols (true,prior) closing = (false,closing :: prior) := by
      simp [advance, block, ends]
    rw [openBlock, keep, closeBlock, append_prior]
    simp [List.append_assoc]

end Vnpm.Documentation.Definition
