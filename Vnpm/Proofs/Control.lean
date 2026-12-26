import Vnpm.CLI.BufferedOutput
import Vnpm.Proofs.Json

namespace Vnpm.CLI.Display

theorem Buffer.enqueue_flush (s : Buffer) (a : Argument) :
    (s.enqueue a).flush.2 = s.flush.2 ++ [a.clean] := by
  simp [enqueue,flush]

theorem Buffer.paused_standard (s : Buffer) (a : Argument) (h : s.paused = true) :
    (s.standard a).2 = [] ∧ (s.standard a).1.flush.2 = s.flush.2 ++ [a.clean] := by
  simp [standard,h,enqueue_flush]

theorem Buffer.flush_once (s : Buffer) (a : Argument) :
    s.flush.1.flush.2 = [] ∧ s.flush.1.standard a = (s.flush.1,[a.clean]) := by
  simp [flush,standard]

theorem queued_order (items : List Json) (s : Buffer) :
    (items.foldl (fun (q : Buffer) v => q.enqueue (.plain (.value v))) s).flush.2 =
      s.flush.2 ++ items.map (fun v => (Argument.plain (.value v)).clean) := by
  induction items generalizing s with
  | nil => simp
  | cons x xs ih => simp [ih,Buffer.enqueue_flush]

theorem buffered_text_order (items : List Json) :
    bufferedText items =
      String.join (items.map fun v => (Argument.plain (.value v)).clean ++ "\n") := by
  simp only [bufferedText, queued_order]
  simp [Buffer.flush,Function.comp_def]

theorem redact_array_length (items : List Json) :
    (redactItem (.arr items)).items.length = items.length := by
  simp [redactItem, Json.items]

theorem redact_last_field (xs : Json.Fields) (key : String) (value : Json) :
    (redactItem (.obj (xs ++ [(key, value)]))).get? (Config.redact key) =
      some (redactItem value) := by
  rw [redactItem, List.map_append]
  exact Json.object_last _ _ _

theorem control_allowed (c : Char) (rest : List Char) (special : control c = true)
    (raw : allowed c rest = true) : c = '\x1b' ∧ sgr rest = true := by
  simpa [allowed, special] using raw

theorem visible_printable (c : Char) (special : control c = true) :
    32 ≤ (visible c).toNat ∧ (visible c).toNat ≤ 126 := by
  simp [control] at special
  let n := if c.toNat ≤ 31 then c.toNat + 64 else c.toNat - 64
  have h : n.isValidChar := by unfold Nat.isValidChar n; split <;> omega
  have eq : (Char.ofNat n).toNat = n := by
    simp [Char.ofNat, h, Char.toNat, Char.ofNatAux]
  change 32 ≤ (Char.ofNat n).toNat ∧ (Char.ofNat n).toNat ≤ 126
  rw [eq]
  unfold n
  split <;> omega

theorem untouched (s : String) (plain : ∀ c ∈ s.toList, control c = false) :
    format s = s.replace "\r\n" "\n" := by
  have h : s.toList.any control = false :=
    List.any_eq_false.mpr fun c mem eq => Bool.false_ne_true ((plain c mem).symm.trans eq)
  simp [format, h]

end Vnpm.CLI.Display
