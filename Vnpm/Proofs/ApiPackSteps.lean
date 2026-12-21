import Vnpm.Api.PackSteps

namespace Vnpm.Api.PackSteps

open Step

theorem prepack_iff (dir hooks memo disk : Bool) :
    prepack ∈ schedule dir hooks memo disk ↔ dir = true ∧ hooks = true := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem prepare_iff (dir hooks memo disk : Bool) :
    prepare ∈ schedule dir hooks memo disk ↔ dir = true ∧ hooks = true := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem postpack_iff (dir hooks memo disk : Bool) :
    postpack ∈ schedule dir hooks memo disk ↔ dir = true ∧ hooks = true := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem refresh_iff (dir hooks memo disk : Bool) :
    refresh ∈ schedule dir hooks memo disk ↔ dir = true := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem cache_iff (dir hooks memo disk : Bool) :
    cache ∈ schedule dir hooks memo disk ↔ memo = true := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem write_iff (dir hooks memo disk : Bool) :
    write ∈ schedule dir hooks memo disk ↔ disk = true := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem one_archive (dir hooks memo disk : Bool) :
    archive ∈ schedule dir hooks memo disk ∧ (schedule dir hooks memo disk).Nodup := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem preparation_order (memo disk : Bool) :
    (schedule true true memo disk).take 4 = [prepack,refresh,prepare,archive] := by
  cases memo <;> cases disk <;> decide

theorem write_before_postpack (memo : Bool) :
    (schedule true true memo true).reverse.take 2 = [postpack,write] := by
  cases memo <;> decide

theorem archive_before_write (dir hooks memo : Bool) :
    (schedule dir hooks memo true).idxOf archive < (schedule dir hooks memo true).idxOf write := by
  cases dir <;> cases hooks <;> cases memo <;> decide

theorem reconstruct (dir hooks memo disk : Bool) :
    (groups dir hooks memo disk).flatten = schedule dir hooks memo disk := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem transfer_scope (dir hooks memo disk : Bool) :
    (groups dir hooks memo disk)[1]? = some
      ((if dir then (if hooks then [refresh,prepare] else [refresh]) else []) ++ [archive]) := by
  cases dir <;> cases hooks <;> cases memo <;> cases disk <;> decide

theorem absent_on_retry (step : Step) (eligible : during step = true) :
    step ≠ prepack ∧ step ≠ postpack ∧ step ≠ write ∧ step ≠ cache := by
  revert eligible
  cases step <;> decide

theorem retry_limited (code : String) :
    retry (.arr [.str code,.bool true]) = .ok (.arr [.bool (retriable code),.bool false]) := by
  simp [retry]

theorem retry_allowed (code : String) :
    retry (.arr [.str code,.bool false]) = .ok (.arr [.bool true,.bool true]) ↔
      code = "ENOENT" ∨ code = "EISDIR" ∨ code = "EINTEGRITY" ∨ code = "Z_DATA_ERROR" := by
  simp [retry,retriable]

end Vnpm.Api.PackSteps
