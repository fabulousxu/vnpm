import Vnpm.Api.ConfigHelp

namespace Vnpm.Api.ConfigHelp

theorem width_bounds (n : Nat) : 15 ≤ width n ∧ width n ≤ 75 := by
  unfold width
  omega

theorem narrow (n : Nat) (h : n ≤ 20) : width n = 15 := by
  unfold width
  omega

theorem wide (n : Nat) (h : 80 ≤ n) : width n = 75 := by
  unfold width
  omega

theorem line_break (cols : Nat) (line : Line) (word : String) :
    step cols line word = ⟨line.text ++ "\n" ++ word,units word⟩ ↔
      line.lastWidth > 0 ∧ line.lastWidth + units word > cols := by
  unfold step
  simp only [Bool.and_eq_true,decide_eq_true_eq]
  split
  · simp [*]
  · simp [*]

theorem fits (cols : Nat) (line : Line) (word : String)
    (h : line.lastWidth + units word ≤ cols) :
    (step cols line word).text = line.text ++ " " ++ word ∧
      (step cols line word).lastWidth ≤ cols + 1 := by
  simp [step,Nat.not_lt.mpr h]
  omega

theorem fence_open (cols : Nat) (text : String)
    (openTag : text.startsWith "```" = true) :
    block cols false text = (!text.endsWith "```",text) := by simp [block,openTag]

theorem code_unchanged (cols : Nat) (text : String) :
    (block cols true text).2 = text := by rfl

theorem code_end (cols : Nat) (text : String) :
    (block cols true text).1 = false ↔ text.endsWith "```" = true := by simp [block]

theorem until_end (cols : Nat) (blocks acc : List String)
    (h : ∀ b ∈ blocks, b.endsWith "```" = false) :
    blocks.foldl (fun (code,prior) b =>
      let (next,result) := block cols code b
      (next,result :: prior)) (true,acc) = (true,blocks.reverse ++ acc) := by
  induction blocks generalizing acc with
  | nil => rfl
  | cons b bs ih =>
    have stepTag : block cols true b = (true,b) := by
      simp [block,h b (by simp)]
    have next := ih (b :: acc) (fun k hk => h k (by simp [hk]))
    simp only [List.foldl_cons,stepTag,List.reverse_cons,List.append_assoc,List.singleton_append]
    exact next

end Vnpm.Api.ConfigHelp
