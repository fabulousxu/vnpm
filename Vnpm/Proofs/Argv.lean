import Vnpm.CLI.Argv

namespace Vnpm.CLI.Argv

/-- Once scanning stops, any suffix is preserved verbatim. No options or warnings
    can be injected by the program arguments after the delimiter. -/
theorem stopped_suffix (tail : List String) (st : Scan) (h : st.stopped = true) :
    tail.foldlM step st = Except.ok { st with reversed := tail.reverse ++ st.reversed } := by
  induction tail generalizing st with
  | nil => rfl
  | cons a tail ih =>
    rw [List.foldlM_cons]
    rw [show step st a = .ok { st with reversed := a :: st.reversed } by simp only [step, stepWith, h, ↓reduceIte]]
    change tail.foldlM step { st with reversed := a :: st.reversed } = _
    simpa [List.reverse_cons, List.append_assoc] using
      ih { st with reversed := a :: st.reversed } h

theorem delimiter (st : Scan) (active : st.stopped = false) (ready : st.pending = none) :
    step st "--" = .ok { st with stopped := true } := by
  simp [step, stepWith, active, offer, ready,
    show isTerminator "--" = true by decide]

/-- Provided a delimiter is read at a flag boundary, the final positional list
    is exactly the previous positional arguments followed by the untouched suffix. -/
theorem delimiter_suffix (st : Scan) (active : st.stopped = false)
    (ready : st.pending = none) (tail : List String) :
    (("--" :: tail).foldlM step st).map Scan.finish =
      .ok { st.finish with positional := st.finish.positional ++ tail } := by
  rw [List.foldlM_cons, delimiter st active ready]
  change (tail.foldlM step { st with stopped := true }).map Scan.finish = _
  rw [stopped_suffix tail _ rfl]
  simp [Scan.finish, Scan.flush, ready, Except.map]

end Vnpm.CLI.Argv
