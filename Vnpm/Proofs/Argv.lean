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
    rw [show step st a = .ok { st with reversed := a :: st.reversed } by simp only [step, stepWith, transition, Except.map, h, ↓reduceIte]]
    change tail.foldlM step { st with reversed := a :: st.reversed } = _
    simpa [List.reverse_cons, List.append_assoc] using
      ih { st with reversed := a :: st.reversed } h

theorem delimiter (st : Scan) (active : st.stopped = false) (ready : st.pending = none) :
    step st "--" = .ok { st with stopped := true } := by
  simp [step, stepWith, transition, Except.map, active, offer, ready,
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

/-- Every prefix (including failure) uses the exact option scanner. -/
theorem trace_projection (args : List String) (st : Scan) (acc : Array String) :
    (args.foldlM traceStep (st, acc)).map Prod.fst = args.foldlM step st := by
  induction args generalizing st acc with
  | nil => rfl
  | cons word tail ih =>
    rw [List.foldlM_cons, List.foldlM_cons]
    cases h : transition {} st word with
    | error e =>
      simp only [traceStep, step, stepWith, h, Except.map, Bind.bind, Except.bind]
    | ok result =>
      rcases result with ⟨next, words⟩
      simp only [traceStep, step, stepWith, h, Except.map, Bind.bind, Except.bind,
        Pure.pure, Except.pure]
      exact ih next _

/-- After the option terminator a logged argument has the original spelling. -/
theorem trace_stopped (args : List String) (st : Scan) (acc : Array String)
    (h : st.stopped = true) :
    args.foldlM traceStep (st, acc) =
      .ok ({ st with reversed := args.reverse ++ st.reversed }, acc ++ args.toArray) := by
  induction args generalizing st acc with
  | nil => simp [List.foldlM_nil]; rfl
  | cons word tail ih =>
    rw [List.foldlM_cons]
    have start : traceStep (st, acc) word =
        .ok ({ st with reversed := word :: st.reversed }, acc ++ #[word]) := by
      simp only [traceStep, transition, h, ↓reduceIte]
      rfl
    rw [start]
    change tail.foldlM traceStep _ = _
    rw [ih { st with reversed := word :: st.reversed } _ h]
    rw [List.reverse_cons, List.toArray_cons word tail, Array.append_assoc, List.append_assoc]
    rfl

end Vnpm.CLI.Argv
