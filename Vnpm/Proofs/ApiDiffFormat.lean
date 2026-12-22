import Vnpm.Api.DiffFormat
import Vnpm.Proofs.ApiMembership

namespace Vnpm.Api.DiffFormat

theorem text_iff (name : String) (force : Bool) :
    classify (.arr [.str name,.bool force]) = .ok (.bool true) ↔
      force = true ∨ Diff.extension name ∉ Diff.binaryExtensions := by
  simp [classify, printable, Diff.textFile]

theorem binary_iff (name : String) (force : Bool) :
    classify (.arr [.str name,.bool force]) = .ok (.bool false) ↔
      force = false ∧ Diff.extension name ∈ Diff.binaryExtensions := by
  simp [classify, printable, Diff.textFile]

theorem missing_iff (raw : Json) : side raw = .ok none ↔ raw = .null := by
  unfold side
  split <;> simp_all

theorem present_iff (raw : Json) (f : Diff.File) :
    side raw = .ok (some f) ↔
      (f.opaqueId = none ∧ raw = .arr [.str f.content,.str f.mode]) ∨
      ∃ id, f.opaqueId = some id ∧ f.content = "" ∧ raw = .arr [.bool id,.str f.mode] := by
  cases f with
  | mk data mode token =>
    cases token <;> unfold side <;> split <;> simp_all
    · intro; exact and_comm
    · rename_i id _ _ _ impossible
      cases id <;> exact fun _ => by first | exact impossible.1 _ | exact impossible.2 _

theorem pair_iff (raw : Json) (f : Diff.Pair) :
    pair raw = .ok f ↔ ∃ a b, raw = .arr [.str f.name,a,b] ∧
      side a = .ok f.a ∧ side b = .ok f.b := by
  cases f
  unfold pair
  split
  · simp [bound_success,pure,Except.pure,and_assoc]
    constructor
    · rintro ⟨a,h,b,k,e,rfl,rfl⟩
      exact ⟨e,h,k⟩
    · rintro ⟨e,h,k⟩
      exact ⟨_,h,_,k,e,rfl,rfl⟩
  · rename_i x h
    constructor
    · intro bad; contradiction
    · rintro ⟨a,b,eq,_,_⟩
      exact (h _ a b eq).elim

theorem order (rows : List Json) (files : List Diff.Pair)
    (ok : rows.mapM pair = .ok files) :
    rows.length = files.length ∧
      ∀ (i : Nat) f, files[i]? = some f → ∃ row, rows[i]? = some row ∧ pair row = .ok f := by
  induction rows generalizing files with
  | nil =>
    change Except.ok [] = _ at ok
    cases ok
    simp
  | cons row rest ih =>
    rw [List.mapM_cons] at ok
    cases first : pair row with
    | error _ => rw [first] at ok; contradiction
    | ok head =>
      cases more : rest.mapM pair with
      | error _ => rw [first,more] at ok; contradiction
      | ok tail =>
        rw [first,more] at ok
        cases ok
        obtain ⟨length,atIndex⟩ := ih tail more
        refine ⟨by simp [length], ?_⟩
        intro i f found
        cases i with
        | zero =>
          simp at found
          exact ⟨row,rfl,found ▸ first⟩
        | succ i => exact atIndex i f found

theorem success (raw : Json) (a b : String) (rows : List Json) (out : String) :
    format (.arr [raw,.str a,.str b,.arr rows]) = .ok (.str out) ↔
      ∃ opts files, options raw = .ok opts ∧ rows.mapM pair = .ok files ∧
        Diff.format opts a b files = .ok out := by
  simp only [format,bound_success]
  constructor
  · rintro ⟨o,ok,f,valid,result⟩
    refine ⟨o,f,ok,valid,?_⟩
    unfold render at result
    split at result
    · cases result; assumption
    · contradiction
  · rintro ⟨o,f,ok,valid,result⟩
    exact ⟨o,ok,f,valid,by simp [render,result]⟩

theorem failure (opts : Diff.Options) (a b : String) (files : List Diff.Pair) (reason : String)
    (err : Diff.format opts a b files = .error reason) :
    render opts a b files = .error (errorFor reason) := by
  simp [render,err]

theorem plain_error (reason : String) (ordinary : reason ≠ Diff.bufferError) :
    errorFor reason = {code := "EDIFF", message := reason} := by simp [errorFor,ordinary]

theorem buffer_error (opts : Diff.Options) (a b : String) (f : Diff.Pair)
    (names : opts.nameOnly = false) (changed : f.a ≠ f.b) (text : Diff.textFile f.name = true)
    (opaqueValue : f.hasBuffer = true) :
    Diff.filePatch opts a b f = .error Diff.bufferError ∧
    errorFor Diff.bufferError = {name := "TypeError", message := Diff.bufferError} := by
  simp [Diff.filePatch,names,changed,text,opaqueValue,errorFor]
  rfl

theorem buffer_equivalence (a b : Bool) (x y : String) :
    (side (.arr [.bool a,.str x]) = side (.arr [.bool b,.str y])) ↔ a = b ∧ x = y := by
  simp [side,and_comm]

theorem text_distinct (id : Bool) (s a b : String) :
    side (.arr [.bool id,.str a]) ≠ side (.arr [.str s,.str b]) := by simp [side]

theorem same_file (opts : Diff.Options) (a b name : String) (f : Option Diff.File) :
    Diff.filePatch opts a b ⟨name,f,f⟩ = .ok "" := by
  simp [Diff.filePatch,pure,Except.pure]

theorem name_only (opts : Diff.Options) (a b : String) (f : Diff.Pair)
    (names : opts.nameOnly = true) (changed : f.a ≠ f.b) :
    Diff.filePatch opts a b f = .ok (f.name ++ "\n") := by
  simp [Diff.filePatch,names,changed,pure,Except.pure]

end Vnpm.Api.DiffFormat
