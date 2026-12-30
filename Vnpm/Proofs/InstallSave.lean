import Vnpm.Runtime.SaveInstall
import Vnpm.Proofs.Update

namespace Vnpm.Install.Save

theorem mirror_valid (spec old : String) (left right : SemVer.Range)
    (newRange : SemVer.Range.parse spec = some left)
    (oldRange : SemVer.Range.parse old = some right) :
    mirror true true false spec old = .ok (!left.intersects right) := by
  simp [mirror, SemVer.Range.checkedIntersection, newRange, oldRange, Except.map]

theorem mirror_invalid_new (spec old : String) (invalid : SemVer.Range.parse spec = none) :
    mirror true true false spec old = .error (SemVer.Range.badComparator spec) := by
  simp [mirror, SemVer.Range.checkedIntersection, invalid, Except.map]

theorem mirror_invalid_old (spec old : String) (left : SemVer.Range)
    (parsed : SemVer.Range.parse spec = some left) (invalid : SemVer.Range.parse old = none) :
    mirror true true false spec old = .error (SemVer.Range.badComparator old) := by
  simp [mirror, SemVer.Range.checkedIntersection, parsed, invalid, Except.map]

theorem mirror_skip (declared dev localDep : Bool) (spec old : String)
    (skip : declared = false ∨ dev = false ∨ localDep = true) :
    mirror declared dev localDep spec old = .ok declared := by
  cases declared <;> cases dev <;> cases localDep <;> simp_all [mirror]

theorem ci_preserves_project (p : Policy) (ci : p.command = "ci") :
    p.manifests = false ∧ p.lock = false := by
  simp [Policy.manifests, Policy.lock, Policy.project, ci]

theorem dry_writes_nothing (p : Policy) (dry : p.dry = true) :
    p.manifests = false ∧ p.lock = false ∧ p.hidden = false := by
  simp [Policy.manifests, Policy.lock, Policy.project, Policy.hidden, dry]

theorem global_writes_no_project_metadata (p : Policy) (g : p.globalMode = true) :
    p.manifests = false ∧ p.lock = false ∧ p.hidden = false := by
  simp [Policy.manifests, Policy.lock, Policy.project, Policy.hidden, g]

theorem update_lock_without_manifest (p : Policy) (project : p.project = true)
    (enabled : p.useLock = true) (update : p.updated = true) (save : p.save = false) :
    p.lock = true ∧ p.manifests = false := by
  simp [Policy.manifests, Policy.lock, project, enabled, update, save]

theorem hidden_is_v3 (s : Lockfile.State) : Lockfile.outputVersion (hidden s) = .num 3 := by
  simp [hidden, Lockfile.outputVersion]

end Vnpm.Install.Save

namespace Vnpm.Runtime.Reify

open Vnpm.Install

theorem Publication.invalid_save {p : Save.Policy} (job : Publication p)
    (out : Completed) (bad : SaveError) (saved : Completed)
    (completed : job.complete (.ok out) = .ok saved)
    (noPrior : out.saveError = none) (error : saved.saveError = some bad) :
    p.manifests = true ∧ job.writes = [] ∧ saved.tree = out.tree ∧ saved.plan = out.plan := by
  unfold complete at completed
  split at completed
  · cases completed
    rw [noPrior] at error
    contradiction
  · rename_i token _
    cases completed
    exact ⟨token.property.1, token.property.2, rfl, rfl⟩

theorem ci_write_targets (s : Scheduled) (job : Publication (policy s)) (ci : s.ctx.cmd = "ci")
    (w : Transaction.Write) (included : w ∈ job.writes) :
    w.rel = Save.hiddenFile ∨ w.rel = "yarn.lock" := by
  have allow := job.allowed w included
  have noProject := Save.ci_preserves_project (policy s) ci
  simp [Save.Policy.permits, noProject.1, noProject.2] at allow
  exact allow.2

end Vnpm.Runtime.Reify

namespace Vnpm.Resolver.Requests

theorem namedAdds_iff (loc source name : String) (specs : List (String × String)) :
    (source,name) ∈ namedAdds loc specs ↔ source = loc ∧ name ≠ "" ∧
      ∃ spec, (name,spec) ∈ specs := by
  simp [namedAdds]
  grind

end Vnpm.Resolver.Requests

namespace Vnpm.Install.Save

open Resolver Graph Package

theorem missing_add_iff (p : Policy) (t : Tree) (all : Bool) (input : Requests.Prepared) :
    p.missingAdd t all input = true ↔
      p.manifests = true ∧ (input.missingName = true ∨ (all = false ∧
        ∃ loc name, (loc,name) ∈ input.resolvedAdd ∧ edge? t loc name = none)) := by
  simp [Policy.missingAdd,List.any_eq_true]

theorem skip_missing (p : Policy) (t : Tree) (all : Bool) (input : Requests.Prepared)
    (disabled : p.manifests = false) : p.missingAdd t all input = false := by
  simp [Policy.missingAdd,disabled]

/-- The presence of a destination is irrelevant for this failure. -/
theorem resolved_edges (p : Policy) (t : Tree) (all : Bool) (input : Requests.Prepared)
    (named : input.missingName = false)
    (present : ∀ loc name, (loc,name) ∈ input.resolvedAdd → (edge? t loc name).isSome) :
    p.missingAdd t all input = false := by
  rw [← Bool.not_eq_true,missing_add_iff]
  rintro ⟨_,h|⟨_,loc,name,mem,missing⟩⟩
  · simp [named] at h
  · have ok := present loc name mem
    simp [missing] at ok

theorem collected {c : Changes} {loc : String} {n : Node} (edit : loc ∈ c.edited)
    (atLoc : c.tree.node? loc = some n) {group : String} (g : group ∈ Update.depTypes)
    {entry : String × Json} (mem : entry ∈ Update.entries (n.pkg.get group)) :
    entry.1 ∈ c.names := by
  refine List.mem_flatMap.mpr ⟨loc,edit,?_⟩
  simpa [atLoc] using Update.dependency_mem n.pkg group g mem

theorem checked_map (f : α → Option β) (xs : List α) :
    (xs.mapM f).isSome = true ↔ ∀ x ∈ xs, (f x).isSome = true := by
  induction xs with
  | nil => simp
  | cons x xs ih =>
    cases h : f x <;> cases rest : xs.mapM f <;>
      simp [List.mapM_cons,h,← ih,rest] at *

theorem ranked_iff (table : NameOrder.Table) (pkg : Json) :
    (rankedGroups table pkg).isSome = true ↔
      ∀ name ∈ Update.dependencyNames pkg, name ∈ table := by
  rw [rankedGroups,checked_map]
  simp [Update.dependencyNames,List.mem_flatMap,Option.isSome_iff_exists,Option.bind_eq_some_iff]
  constructor
  · intro h name group g v mem
    have complete := (NameOrder.covered table Prod.fst (Update.entries (pkg.get group))).mp
      (Option.isSome_iff_exists.mpr (h group g))
    exact complete (name,v) mem
  · intro h group g
    apply Option.isSome_iff_exists.mp
    apply (NameOrder.covered ..).mpr
    exact fun p mem => h p.1 group g p.2 mem

theorem manifest_ready (order : Option NameOrder.Table) (original pkg : Json) :
    (checkedManifest order original pkg).isSome = true ↔
      match order with
      | none => NameOrder.printable (Update.dependencyNames pkg) = true
      | some table => ∀ name ∈ Update.dependencyNames pkg, name ∈ table := by
  cases order with
  | none => simp [checkedManifest]
  | some table => simp [checkedManifest,ranked_iff]

theorem changes_ready {c : Changes} {loc : String} {n : Node} (edit : loc ∈ c.edited)
    (atLoc : c.tree.node? loc = some n) (original : Json)
    {reply : Json} {table : NameOrder.Table}
    (decoded : NameOrder.table? c.names.eraseDups reply = some table) :
    (checkedManifest (some table) original n.pkg).isSome = true := by
  rw [manifest_ready]
  intro name mem
  apply ((NameOrder.table_valid decoded).1 name).mpr
  rw [List.mem_eraseDups]
  exact List.mem_flatMap.mpr ⟨loc,edit,by simpa [atLoc] using mem⟩

theorem ranked_fields (table : NameOrder.Table) (pkg : Json) {groups : List (String × Json.Fields)}
    (ok : rankedGroups table pkg = some groups) (key : String) (mem : key ∈ Update.depTypes) :
    ∃ fields, (key,fields) ∈ groups ∧ fields.Perm (Update.entries (pkg.get key)) ∧
      fields.Pairwise fun a b => ∃ x y, table[a.1]? = some x ∧ table[b.1]? = some y ∧
        Archive.PackageOrder.before x y := by
  unfold rankedGroups at ok
  obtain ⟨p,listed,read⟩ := (NameOrder.map_checked ok).2 key mem
  simp [Option.bind_eq_some_iff] at read
  obtain ⟨fields,h,rfl⟩ := read
  exact ⟨fields,listed,NameOrder.perm _ _ _ _ h,NameOrder.ordered _ _ h⟩

end Vnpm.Install.Save

namespace Vnpm.Runtime.Reify

open Install Graph Package

theorem refresh_preserves_git (snap : Snapshot) (tree : Tree)
    (permitted : canRefreshHidden snap tree = true)
    (n : Node) (present : n ∈ tree.all) (pin : n.resolved.contains '#' = true)
    (git : tree.opts.gitAddress n.resolved = true) :
    let previous := (snap.files[Save.hiddenFile]?.join.bind fun raw => (Json.parseFile raw).toOption)
    (((previous.getD .null).get "packages").get n.location).text "resolved" = n.resolved := by
  have included : n ∈ tree.all.filter (fun k => k.resolved.contains '#' && tree.opts.gitAddress k.resolved) := by
    simp only [List.mem_filter, Bool.and_eq_true]
    exact ⟨present,pin,git⟩
  simp only [canRefreshHidden] at permitted
  split at permitted
  · rename_i empty
    rw [List.isEmpty_iff.mp empty] at included
    contradiction
  · exact beq_iff_eq.mp (List.all_eq_true.mp permitted n included)

theorem manifest_write_targets {snap : Snapshot} {node : Node} {order : Option NameOrder.Table}
    {w : Transaction.Write} (h : manifestWrite snap node order = .ok (some w)) :
    w.rel = Location.join node.location "package.json" ∧
    ∃ doc pkg, Save.checkedManifest order doc node.pkg = some pkg := by
  unfold manifestWrite at h
  cases old : snap.content (Location.join node.location "package.json") with
  | error e => simp [old,Bind.bind,Except.bind] at h
  | ok raw =>
    cases decode : Package.decode (Location.join node.location "package.json") (raw.getD "{}") with
    | error e => simp [old,decode,Except.mapError,Bind.bind,Except.bind] at h
    | ok doc =>
      cases checked : Save.checkedManifest order doc.content node.pkg with
      | none => simp [old,decode,checked,Except.mapError,Bind.bind,Except.bind] at h
      | some pkg =>
        refine ⟨?_,doc.content,pkg,checked⟩
        simp [old,decode,checked,Except.mapError,Bind.bind,Except.bind] at h
        cases raw <;> simp [Pure.pure,Except.pure,Option.map_eq_some_iff] at h <;> grind

end Vnpm.Runtime.Reify
