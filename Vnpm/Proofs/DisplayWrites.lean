import Vnpm.Proofs.Progress

namespace Vnpm.CLI.Progress

open Config

theorem records_text (rows : List (List Char)) :
    (String.join (records rows)).toList = ['\n'].intercalate rows := by
  induction rows using records.induct <;>
    simp_all [records,List.intercalate_cons_of_ne_nil]

theorem messages_text (text : String) : String.join (messages text) = text := by
  rw [← String.toList_inj,messages,records_text,List.intercalate_splitOn]

theorem writes_streams (cfg : Layers) (r : Result) :
    let w := writes cfg r
    String.join w.before ++ String.join w.after = r.stderr ∧ w.stdout = r.stdout ∧ w.code = r.exitCode := by
  simp only [writes,← String.join_append,List.take_append_drop,messages_text,and_self]

theorem formatted_streams (cfg : Layers) (r : Result) (normal : r.resumeProgress = false) :
    let w := writes cfg (finish cfg r)
    String.join (w.before ++ w.after) = Display.format r.stderr ∧
      w.stdout = Display.format r.stdout ∧ w.code = r.exitCode := by
  have h := writes_streams cfg (finish cfg r)
  dsimp only
  rw [String.join_append]
  exact ⟨h.1.trans (no_repaint cfg r (.inl normal)), h.2.1, h.2.2⟩

theorem no_footer (cfg : Layers) (r : Result)
    (absent : r.stderr.endsWith (Display.format (exitLog cfg)) = false) :
    (writes cfg r).before = messages r.stderr ∧ (writes cfg r).after = [] := by
  simp [writes,absent]

end Vnpm.CLI.Progress
