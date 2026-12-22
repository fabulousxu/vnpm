import Vnpm.Api.ConfigAuth

namespace Vnpm.Api.ConfigAuth

open Config Config.Auth

theorem absent (loc : Edit.Location) (scope key : String) (peer : Bool) :
    inspect loc scope key false peer = none := by rfl

theorem obsolete_removed (loc : Edit.Location) (scope key : String) (peer : Bool)
    (old : key ∈ obsolete) :
    inspect loc scope key true peer = some ⟨loc,key,none⟩ := by
  simp [inspect,old]

theorem incomplete_removed (loc : Edit.Location) (scope key matching : String)
    (pair : paired key = some matching) :
    inspect loc scope key true false = some ⟨loc,key,none⟩ := by
  simp [inspect,pair]

theorem rename_iff (loc : Edit.Location) (scope key : String) (peer : Bool) :
    inspect loc scope key true peer = some ⟨loc,key,some (scope ++ ":" ++ key)⟩ ↔
      key ∉ obsolete ∧ ((paired key).isSome = true → peer = true) := by
  simp [inspect]

theorem cannot_clobber (original : Bool) : repair true original = .remove := by rfl

theorem take_raw (occupied original : Bool) :
    repair occupied original = .raw ↔ occupied = false ∧ original = true := by
  cases occupied <;> cases original <;> simp [repair]

theorem use_current (occupied original : Bool) :
    repair occupied original = .current ↔ occupied = false ∧ original = false := by
  cases occupied <;> cases original <;> simp [repair]

theorem malformed (whereName scope : String) (flags : List Json) (arity : flags.length ≠ names.length) :
    inspectFile (.arr [.str whereName,.str scope,.arr flags]) = .error invalid := by
  simp [inspectFile,arity]
  split <;> rfl

theorem successful (files : List Json) (all : List (List Problem))
    (accepted : files.mapM inspectFile = .ok all) (clean : all.flatten = []) :
    check (.arr files) = .ok .null := by
  simp only [check,accepted,bind,Except.bind,clean]
  rfl

theorem reported (files : List Json) (all : List (List Problem))
    (accepted : files.mapM inspectFile = .ok all) (bad : all.flatten ≠ []) :
    check (.arr files) = .ok (.arr [.str (invalidMessage all.flatten),.arr (all.flatten.map encode)]) := by
  simp only [check,accepted,bind,Except.bind]
  have h : all.flatten.isEmpty = false := by simp [bad]
  rw [h]
  rfl

end Vnpm.Api.ConfigAuth
