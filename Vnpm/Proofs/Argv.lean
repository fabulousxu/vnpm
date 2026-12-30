import Vnpm.CLI.Argv

namespace Vnpm.CLI.Argv

/-- A successful read by the pending type takes precedence even over a
    delimiter or shorthand. Consuming it must not change any remaining word. -/
theorem consumed_step (table : Table) (st : Scan) (p : Pending) (word : String) (v : Config.Value)
    (active : st.stopped = false) (waiting : st.pending = some p)
    (accept : p.consume? word st.localAddresses = some v) :
    transition table st word = .ok (st.put p v, [word]) := by
  simp [transition,offer,active,waiting,accept]

/-- A bare Array only accumulates values. Unlike [String, Array],
    nopt gives it no string alternative after a Boolean negation. -/
theorem negated_array (key word : String) (neg eq : Bool) (addresses : List String)
    (yes : word ≠ "true") (no : word ≠ "false") :
    (Pending.mk key (some .array) (some neg) eq).consume? word addresses = none := by
  simp [Pending.consume?,Pending.isBool,Config.Kind.nullable,yes,no,
    show (Config.Kind.array == Config.Kind.color) = false by rfl,
    show (Config.Kind.array == Config.Kind.browser) = false by rfl,
    Pending.alternative?,guard]

theorem negated_number (key word : String) (neg eq : Bool) (addresses : List String)
    (yes : word ≠ "true") (no : word ≠ "false") (nonnull : word ≠ "null")
    (provided : word.isEmpty = false) :
    (Pending.mk key (some .nullableNumber) (some neg) eq).consume? word addresses =
      Config.Numeric.parse? word := by
  simp [Pending.consume?,Pending.isBool,Config.Kind.nullable,yes,no,nonnull,
    Pending.alternative?,provided,guard]
  rfl

theorem negated_choice (key word : String) (neg eq : Bool) (addresses : List String)
    (yes : word ≠ "true") (no : word ≠ "false") (provided : word.isEmpty = false)
    (normal : key ≠ "replace-registry-host") (staticKey : key ≠ "local-address") :
    (Pending.mk key (some .choices) (some neg) eq).consume? word addresses =
      if (Config.domains.lookup key).getD [] |>.contains word then some (.text word) else none := by
  simp [Pending.consume?,Pending.isBool,Config.Kind.nullable,yes,no,
    show (Config.Kind.choices == Config.Kind.color) = false by rfl,
    show (Config.Kind.choices == Config.Kind.browser) = false by rfl,
    Pending.alternative?,provided,guard,normal,staticKey]
  split <;> rfl

theorem negated_null_address (neg eq : Bool) (addresses : List String) :
    (Pending.mk "local-address" (some .nullableValue) (some neg) eq).consume? "null" addresses =
      (if addresses.isEmpty then none else some .null) := by
  cases addresses <;> rfl

theorem negated_address (word : String) (neg eq : Bool) (addresses : List String)
    (yes : word ≠ "true") (no : word ≠ "false") (nonnull : word ≠ "null")
    (provided : word.isEmpty = false) :
    (Pending.mk "local-address" (some .nullableValue) (some neg) eq).consume? word addresses =
      if addresses.contains word then some (.text word) else none := by
  simp [Pending.consume?,Pending.isBool,Config.Kind.nullable,yes,no,nonnull,
    show (Config.Kind.nullableValue == Config.Kind.color) = false by rfl,
    show (Config.Kind.nullableValue == Config.Kind.browser) = false by rfl,
    Pending.alternative?,provided,guard]
  split <;> rfl

theorem negated_text (key word : String) (neg eq : Bool) (addresses : List String)
    (yes : word ≠ "true") (no : word ≠ "false") (nonnull : word ≠ "null")
    (provided : word.isEmpty = false) :
    (Pending.mk key (some .nullableText) (some neg) eq).consume? word addresses =
      if word.startsWith "-" && !word.startsWith "--" && word != "-" then none
      else some (.text (JS.trim word)) := by
  simp [Pending.consume?,Pending.isBool,Config.Kind.nullable,yes,no,nonnull,
    show (Config.Kind.nullableText == Config.Kind.color) = false by rfl,
    show (Config.Kind.nullableText == Config.Kind.browser) = false by rfl,
    Pending.alternative?,provided,guard]
  split <;> simp_all <;> grind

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
