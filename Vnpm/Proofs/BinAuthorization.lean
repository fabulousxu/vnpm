import Vnpm.Proofs.BinLinks
import Vnpm.Proofs.Link
import Vnpm.Runtime.BinLinks

namespace Vnpm.Install.BinLinks

open Config Graph

/-- The complete selected row, including its owner, must be the first
    row for a destination not already claimed by an earlier batch. -/
theorem winner_iff (rows : List Owned) (seen : Std.HashSet String) (row : Owned) :
    row ∈ (claim seen rows).1 ↔
      seen.contains row.entry.destination = false ∧
      rows.find? (·.entry.destination == row.entry.destination) = some row := by
  induction rows generalizing seen with
  | nil => simp [claim, collect]
  | cons earlier rest ih =>
    rw [claim_cons, List.find?_cons]
    by_cases same : earlier.entry.destination = row.entry.destination
    · cases taken : seen.contains row.entry.destination <;>
        simp [ih, same, taken, Std.HashSet.contains_insert, eq_comm]
    · have different : row ≠ earlier := by rintro rfl; contradiction
      have distinct : (earlier.entry.destination == row.entry.destination) = false := by simpa using same
      split <;> simp [ih, distinct, different, Std.HashSet.contains_insert]

/-- Recover the actual input node and declaration behind every selected
    row. The script uses the physical directory, the target the installed slot. -/
theorem winner_origin (project : String) (tree : Tree) (nodes : List Node)
    (seen : Std.HashSet String) (row : Owned)
    (chosen : row ∈ (batchPlan project tree nodes seen).1) :
    ∃ n ∈ nodes, n ∈ ordered tree nodes ∧ row.owner = n.realpath ∧
      row.linked = (n.isLink && Materialize.writable n) ∧
      ∃ base key file, Command.binRoot tree n = some base ∧ (key, file) ∈ Package.bins n.pkg ∧
        row.entry.destination = Path.relative project (Path.absolute base key) ∧
        row.entry.script = Path.relative project (Path.absolute n.realpath file) ∧
        row.entry.target = Path.relative base (Path.absolute n.path file) := by
  obtain ⟨_, found⟩ := (winner_iff _ _ row).mp chosen
  obtain ⟨n, orderedNode, here⟩ := List.mem_flatMap.mp (List.mem_of_find?_eq_some found)
  obtain ⟨entry, declared, rfl⟩ := List.mem_map.mp here
  have member : n ∈ nodes := by
    rw [ordered_eq_partitions] at orderedNode
    simp only [List.mem_append, List.mem_mergeSort] at orderedNode
    exact List.mem_partition.mpr orderedNode.symm
  refine ⟨n, member, orderedNode, rfl, rfl, ?_⟩
  cases slot : Command.binRoot tree n with
  | none => simp [entries, slot] at declared
  | some base =>
    simp [entries, slot] at declared
    obtain ⟨key, file, mk, rfl⟩ := declared
    exact ⟨base, key, file, rfl, mk, rfl, rfl, rfl⟩

/-- External rebasing requires a writable dependency slot. Its owner
    must be explicitly authorized for a managed session. -/
theorem external_winner (project : String) (tree : Tree) (nodes : List Node)
    (seen : Std.HashSet String) (row : Owned) (roots : List String)
    (how : Link.Access) (entry : Entry)
    (chosen : row ∈ (batchPlan project tree nodes seen).1)
    (outside : how ≠ .project) (accepted : Link.binSource project row roots = some (how,entry)) :
    safe entry.script = true ∧ (how = .explicitRoot ↔ row.owner ∈ roots) ∧
    ∃ n ∈ nodes, n ∈ ordered tree nodes ∧ n.isLink = true ∧ Materialize.writable n = true ∧
      n.realpath = row.owner ∧ ∃ base key file, Command.binRoot tree n = some base ∧
        (key, file) ∈ Package.bins n.pkg ∧
        entry.destination = Path.relative project (Path.absolute base key) ∧
        entry.target = Path.relative base (Path.absolute n.path file) ∧
        GlobalLayout.relativeScript n.realpath
          (Path.absolute project (Path.relative project (Path.absolute n.realpath file))) = some entry.script := by
  obtain ⟨linked, access, source, dest, target⟩ :=
    Link.bin_source_external project row roots how entry outside accepted
  have checked : safe entry.script = true := by
    have rel := source
    simp only [GlobalLayout.relativeScript] at rel
    split at rel
    · contradiction
    · rename_i valid
      simp at rel
      rw [← rel]
      simpa using valid
  have explicit : how = .explicitRoot ↔ row.owner ∈ roots := by
    unfold Link.access at access
    split at access
    · exact (outside access.symm).elim
    · split at access
      · rename_i member
        simpa [← access] using member
      · rename_i absent
        simpa [← access] using absent
  obtain ⟨n, mem, order, owner, witness, base, key, file, slot, declared, d, s, t⟩ :=
    winner_origin project tree nodes seen row chosen
  have linkedAnd := witness.symm.trans linked
  rw [Bool.and_eq_true] at linkedAnd
  obtain ⟨link, writable⟩ := linkedAnd
  refine ⟨checked, explicit, n, mem, order, link, writable, owner.symm,
    base, key, file, slot, declared, dest.trans d, target.trans t, ?_⟩
  rw [owner, s] at source
  exact source

end Vnpm.Install.BinLinks

namespace Vnpm.Runtime.Executables

open Install.BinLinks System

private theorem bind_ok {α β : Type} (op : IO α) (f : α → IO β)
    (s t : ST.Internal.Void IO.RealWorld) (x : β) :
    (op >>= f) s = .ok x t ↔ ∃ a u, op s = .ok a u ∧ f a u = .ok x t := by
  change EST.bind op f s = .ok x t ↔ _
  unfold EST.bind
  cases op s <;> simp [and_assoc]

private theorem throw_not_ok {α : Type} (err : IO.Error) (s t : ST.Internal.Void IO.RealWorld) (x : α) :
    (throw err : IO α) s ≠ .ok x t := by
  change (EST.Out.error err s : EST.Out IO.Error IO.RealWorld α) ≠ .ok x t
  simp

private theorem pure_ok (s t : ST.Internal.Void IO.RealWorld) :
    (pure () : IO Unit) s = .ok () t ↔ s = t := by
  change (EST.Out.ok () s : EST.Out IO.Error IO.RealWorld Unit) = .ok () t ↔ _
  simp

/-- Consecutive observations in one execution of the read-only branch.
    The final world token belongs to the byte read. This models sequencing,
    without imposing filesystem semantics on the IO primitives. -/
theorem readOnly_fix_iff (dir : FilePath) (rel : String) (mask : Nat)
    (s t : ST.Internal.Void IO.RealWorld) :
    (Source.readOnly dir).fix rel mask s = .ok () t ↔
      ∃ info u, (dir / rel).symlinkMetadata s = .ok info u ∧
        info.byteSize.toNat ≤ Archive.limit ∧
        ∃ modes v, Pack.modes dir [rel] u = .ok modes v ∧
          ∃ prior bytes, modes[0]? = some prior ∧
            IO.FS.readBinFile (dir / rel) v = .ok bytes t ∧
            prior = mode prior mask ∧ repair bytes = bytes := by
  simp only [Source.fix, Source.root, bind_ok]
  refine exists_congr fun info => exists_congr fun u => and_congr_right fun _ => ?_
  by_cases large : info.byteSize.toNat > Archive.limit
  · simp [large, bind_ok, throw_not_ok, Nat.not_le.mpr large]
  simp only [large, ite_false, Nat.le_of_not_gt large, true_and, bind_ok]
  refine exists_congr fun modes => exists_congr fun v => and_congr_right fun _ => ?_
  cases first : modes[0]? with
  | none => simp [throw_not_ok]
  | some prior =>
    simp [bind_ok]
    refine exists_congr fun bytes => ?_
    by_cases ready : prior = mode prior mask ∧ repair bytes = bytes
    · rw [and_iff_left ready]
      simp only [ite_eq_left ready, pure_ok, exists_eq_right]
    · simp only [ready, ite_false, throw_not_ok, and_false, exists_false]

private theorem after_read {α β : Type} {op : IO α} {x : α}
    {s t : ST.Internal.Void IO.RealWorld}
    (read : op s = .ok x t) (f : α → IO β) :
    (op >>= f) s = f x t := by
  change EST.bind op f s = _
  simp only [EST.bind, read]

/-- After complete reads, either requested change produces the exact
    rejection at the world token returned by the byte read. -/
theorem readOnly_fix_refusal (dir : FilePath) (rel : String) (mask : Nat)
    (s u v t : ST.Internal.Void IO.RealWorld)
    (info : IO.FS.Metadata) (modes : Array Nat) (prior : Nat) (bytes : ByteArray)
    (stat : (dir / rel).symlinkMetadata s = .ok info u)
    (bound : info.byteSize.toNat ≤ Archive.limit)
    (perms : Pack.modes dir [rel] u = .ok modes v) (first : modes[0]? = some prior)
    (read : IO.FS.readBinFile (dir / rel) v = .ok bytes t)
    (changed : prior ≠ mode prior mask ∨ repair bytes ≠ bytes) :
    (Source.readOnly dir).fix rel mask s =
      .error (IO.userError s!"Refusing to modify external executable: {dir / rel}") t := by
  have bad : ¬(prior = mode prior mask ∧ repair bytes = bytes) := by
    exact fun ok => changed.elim (· ok.1) (· ok.2)
  simp only [Source.fix, Source.root, after_read stat, Nat.not_lt.mpr bound, gt_iff_lt, ite_false,
    after_read perms, first, after_read read, Bool.and_eq_true, beq_iff_eq, bad]
  rfl

/-- A successful check needs neither a permission nor a content change. -/
theorem readOnly_fix_observations (dir : FilePath) (rel : String) (mask : Nat)
    (ok : MonadAttach.CanReturn ((Source.readOnly dir).fix rel mask) ()) :
    ∃ modes prior bytes, MonadAttach.CanReturn (Pack.modes dir [rel]) modes ∧
      modes[0]? = some prior ∧ MonadAttach.CanReturn (IO.FS.readBinFile (dir / rel)) bytes ∧
      prior < 512 ∧ prior = mode prior mask ∧ repair bytes = bytes := by
  obtain ⟨s, t, run⟩ := ok
  obtain ⟨_, u, _, _, modes, v, perms, prior, bytes, first, read, modeOk, same⟩ :=
    (readOnly_fix_iff dir rel mask s t).mp run
  exact ⟨modes, prior, bytes, ⟨u, v, perms⟩, first, ⟨v, t, read⟩,
    modeOk.symm ▸ no_special_bits prior mask, modeOk, same⟩

/-- The actual build action depends only on sessions for authorized roots,
    including the case where a requested session is missing. -/
theorem build_authorized_sources (tx : Transaction.Session) (tree : Graph.Tree)
    (nodes : List Graph.Node) (claimed : IO.Ref (Std.HashSet String)) (roots : List String)
    (a b : Graph.Map Transaction.Session) (agree : ∀ key ∈ roots, a[key]? = b[key]?) :
    build tx tree nodes claimed roots a = build tx tree nodes claimed roots b := by
  unfold build
  dsimp only
  congr 1
  funext mask
  congr 1
  funext initial
  congr 1
  funext _
  congr 1
  congr 1
  funext row _
  cases c : Install.Link.binSource tx.root.toString row roots with
  | none => rfl
  | some pair =>
    obtain ⟨how, entry⟩ := pair
    cases how with
    | project | readOnly => rfl
    | explicitRoot =>
      have auth := (Install.Link.bin_source_external _ _ _ _ _ (by decide) c).2.1
      rw [agree _ (Install.Link.external_write _ _ _ auth)]

/-- Supplying sessions alone cannot authorize an external write. -/
theorem ordinary_build (tx : Transaction.Session) (tree : Graph.Tree)
    (nodes : List Graph.Node) (claimed : IO.Ref (Std.HashSet String))
    (sources : Graph.Map Transaction.Session) :
    build tx tree nodes claimed [] sources = build tx tree nodes claimed := by
  exact build_authorized_sources tx tree nodes claimed [] sources {} (by simp)

end Vnpm.Runtime.Executables
