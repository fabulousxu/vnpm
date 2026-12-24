import Vnpm.Config.Validation
import Vnpm.Proofs.ConfigWrites
import Vnpm.Proofs.EnvironmentInput

namespace Vnpm.Config

namespace Interpolation

theorem plain_iff (xs : List Char) : Plain xs ↔ ¬ ['$','{'] <:+: xs := by
  induction xs with
  | nil => simp [Plain]
  | cons c xs ih =>
    rw [Plain,ih,List.infix_cons_iff,not_or]
    cases xs <;> simp <;> grind

theorem unchanged (env : Environment) (name : String)
    (literal : Validation.interpolated name = false) :
    interpolate env name = name := by
  have h : Plain name.toList := by
    rw [plain_iff]
    exact String.contains_string_eq_false_iff.mp literal
  exact (interpolate_iff ..).mpr (by simpa using (Render.last (env := env) h))

end Interpolation

namespace EnvironmentInput

/-- Vector from a single expanded property, in its original list order. -/
def values (ctx : Context) (key : String) (raw : Json) : List Value :=
  (environmentItems key (raw.string?.getD "")).map (fun v => field ctx key (.text v))

def assignedValues (env : Environment) (key : String) (xs : Json.Fields) : List Json :=
  xs.filterMap fun (k,v) => if interpolate env k = key then some v else none

theorem assignedValues_iff (env : Environment) (key : String) (xs : Json.Fields) (v : Json) :
    v ∈ assignedValues env key xs ↔ ∃ name, (name,v) ∈ xs ∧
      Interpolation.Render env name.toList key := by
  simp [assignedValues,List.mem_filterMap,← Interpolation.interpolate_iff]

theorem expanded (env : Environment) (key : String) (xs : Json.Fields) :
    writes key (xs.map fun (k,v) => (interpolate env k,v)) = assignedValues env key xs := by
  simp only [writes,assignedValues,List.filterMap_map,Function.comp_def]
  congr 1
  funext p
  simp only [eq_comm]

theorem assigned (ctx : Context) (key : String) (xs : Json.Fields) :
    writes key (xs.flatMap fun (k,raw) =>
      (environmentItems k (raw.string?.getD "")).map fun v => (k,field ctx k (.text v))) =
      (writes key xs).flatMap (values ctx key) := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨k,raw⟩
    rw [List.flatMap_cons,writes.append,writes.cons,ih]
    by_cases eq : key = k
    · subst k
      simp [writes,values,List.filterMap_map,Function.comp_def]
    · simp [writes,eq,List.filterMap_map,Function.comp_def]

theorem loaded (ctx : Context) (key : String) (xs : Json.Fields) (retain : Bool) :
    writes key (environmentFrom ctx xs retain).bindings =
      ((if retain = true ∧ key ∈ dynamicPaths then assignedValues ctx.env key xs
        else (assignedValues ctx.env key xs).getLast?.toList).flatMap (values ctx key)).reverse := by
  unfold environmentFrom
  cases retain
  · simp only [Bool.false_eq_true,↓reduceIte,expandedFields]
    rw [writes.reverse,assigned,writes.object,expanded]
    simp
  · simp only [↓reduceIte]
    rw [writes.reverse,assigned,writes.ordered,expanded]
    simp

theorem literal (env : Environment) (key : String) (xs : Json.Fields)
    (plain : ∀ p ∈ xs, Validation.interpolated p.1 = false) :
    assignedValues env key xs = writes key xs := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨name,raw⟩
    have same := Interpolation.unchanged env name (plain (name,raw) (by simp))
    have rest := ih (fun p h => plain p (List.mem_cons_of_mem _ h))
    unfold assignedValues at *
    rw [writes.cons,List.filterMap_cons]
    by_cases eq : key = name
    · subst name
      simp [same,rest]
    · simp [same,Ne.symm eq,eq,rest]

theorem visible (key : String) (cli env : Layer) :
    writes key (Validation.visibleEnv cli env).bindings =
      if Validation.shadowed cli key then [] else writes key env.bindings := by
  simp only [Validation.visibleEnv,writes,List.filterMap_filter]
  cases sh : Validation.shadowed cli key
  · simp only [Bool.false_eq_true,↓reduceIte]
    congr 1
    funext p
    rcases p with ⟨k,v⟩
    by_cases eq : key = k
    · subst k
      simp [sh]
    · simp [eq]
  · simp only [↓reduceIte,List.filterMap_eq_nil_iff]
    intro p _
    rcases p with ⟨k,v⟩
    by_cases eq : key = k
    · subst k
      simp [sh]
    · simp [eq]

/-- CLI exclusions apply to the normalized source spelling. Only
    surviving properties can contribute to an expanded name. -/
def kept (ctx : Context) (cli : Layer) : Json.Fields :=
  (environmentFields ctx.env).filter fun p => !Validation.shadowed cli p.1

theorem kept_iff (ctx : Context) (cli : Layer) (key : String) (v : Json) :
    v ∈ assignedValues ctx.env key (kept ctx cli) ↔
      ∃ name, (name,v) ∈ environmentFields ctx.env ∧ Validation.shadowed cli name = false ∧
        Interpolation.Render ctx.env name.toList key := by
  rw [assignedValues_iff]
  simp [kept,and_assoc]

theorem plain_values (ctx : Context) (cli : Layer) (key : String)
    (plain : ∀ p ∈ environmentFields ctx.env, Validation.interpolated p.1 = false) :
    assignedValues ctx.env key (kept ctx cli) =
      if Validation.shadowed cli key then [] else ((environmentFields ctx.env).lookup key).toList := by
  rw [literal ctx.env key (kept ctx cli) (fun p mem => plain p (List.mem_filter.mp mem).1)]
  unfold kept
  rw [writes.select key (fun k => !Validation.shadowed cli k)]
  rw [writes.unique key _ (environment_no_duplicates _)]
  cases Validation.shadowed cli key <;> rfl

theorem input (ctx : Context) (cli : Layer) (key : String) :
    let vs := assignedValues ctx.env key (kept ctx cli)
    writes key (Validation.inputEnvironment ctx cli).bindings =
      ((if key ∈ dynamicPaths then vs else vs.getLast?.toList).flatMap (values ctx key)).reverse := by
  dsimp only
  unfold Validation.inputEnvironment
  dsimp only
  split
  · change writes key (environmentFrom ctx (kept ctx cli) true).bindings = _
    rw [loaded]
    simp
  · rename_i no
    have plain : ∀ p ∈ environmentFields ctx.env, Validation.interpolated p.1 = false := by
      simpa [List.any_eq_false] using no
    rw [visible,environmentLayer,loaded,literal _ _ _ plain,
        writes.unique key _ (environment_no_duplicates _),plain_values ctx cli key plain]
    cases Validation.shadowed cli key <;>
      cases (environmentFields ctx.env).lookup key <;> simp

theorem declarations (ctx : Context) (cli : Layer) :
    (Validation.inputEnvironment ctx cli).declaredKeys =
      some ((environmentFields ctx.env).map Prod.fst) := by
  unfold Validation.inputEnvironment
  dsimp only
  split <;> rfl

theorem scalar (ctx : Context) (cli : Layer) (key : String)
    (single : (kinds.lookup key).any Kind.multiple = false) :
    (Validation.inputEnvironment ctx cli).bindings.lookup key =
      (assignedValues ctx.env key (kept ctx cli)).getLast?.map
        (fun v => field ctx key (.text (v.string?.getD ""))) := by
  rw [← writes.head,input]
  have one (xs : List Json) :
      xs.flatMap (values ctx key) = xs.map (fun v => field ctx key (.text (v.string?.getD ""))) := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [values,environmentItems,single,ih]
  rw [one,List.head?_reverse,List.getLast?_map]
  split
  · rfl
  · cases (assignedValues ctx.env key (kept ctx cli)).getLast? <;> rfl

theorem scalar_missing_iff (ctx : Context) (cli : Layer) (key : String)
    (single : (kinds.lookup key).any Kind.multiple = false) :
    (Validation.inputEnvironment ctx cli).bindings.lookup key = none ↔
      ∀ name v, (name,v) ∈ environmentFields ctx.env → Validation.shadowed cli name = false →
        ¬ Interpolation.Render ctx.env name.toList key := by
  rw [scalar ctx cli key single]
  simp only [Option.map_eq_none_iff,List.getLast?_eq_none_iff,List.eq_nil_iff_forall_not_mem,
    kept_iff]
  grind

theorem text_iff (ctx : Context) (cli : Layer) (key raw output : String)
    (kind : kinds.lookup key = some .text)
    (last : (assignedValues ctx.env key (kept ctx cli)).getLast? = some (.str raw)) :
    (Validation.inputEnvironment ctx cli).bindings.lookup key = some (.text output) ↔
      Interpolation.Render ctx.env (JS.trim raw).toList output := by
  rw [scalar ctx cli key (by simp [kind,Kind.multiple]),last]
  simp [Json.string?,DocumentInput.text ctx key raw kind,Interpolation.interpolate_iff]

end EnvironmentInput

end Vnpm.Config
