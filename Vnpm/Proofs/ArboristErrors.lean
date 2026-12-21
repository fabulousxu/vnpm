import Vnpm.Runtime.TreeResolve

namespace Vnpm.Resolver.Candidate

open Graph

theorem request_source {env : Environment} {g : Group} {src : Node} {e : Edge} {q : Request}
    (ok : request env g src e = .ok q) : q.owner = src.location := by
  unfold request at ok
  simp only [bind, Except.bind, pure, Except.pure] at ok
  split at ok
  · contradiction
  · split at ok
    · split at ok
      · cases ok; rfl
      · split at ok
        · split at ok
          · contradiction
          · cases ok; rfl
        · cases ok; rfl
    · cases ok; rfl

theorem failure_origin (g : Group) (q : Request) (e : Edge) (err : Graph.Error) :
    (fetched g e q (.error err)).requiredBy = some q.owner := by
  rfl

theorem moved_origin (tree : Tree) (target : String) (n : Node) :
    (Mutation.clone tree target n).requiredBy = n.requiredBy ∧
    (Mutation.clone tree target n).error = n.error := by
  exact ⟨rfl, rfl⟩

theorem placed_origin (n : Node) (opts : Graph.Options) (nodes : Graph.Map Node) :
    (n.place opts nodes).requiredBy = n.requiredBy := rfl

theorem failed_requester {env : Environment} {g : Group} {src : Node} {e : Edge} {q : Request}
    (ok : request env g src e = .ok q) (err : Graph.Error) (tree : Tree) (target : String) :
    let installed := Mutation.clone tree target (fetched g e q (.error err))
    Runtime.TreeResolve.requiredBy (.package ⟨err, some installed, []⟩) = some src.location := by
  change some q.owner = some src.location
  exact congrArg some (request_source ok)

end Vnpm.Resolver.Candidate

namespace Vnpm.Arborist.Log

theorem open_preserves_path (base file : String) :
    fileInfo base (openHeader ++ file ++ "'") = ("open", file) := by
  have left : (openHeader ++ file ++ "'").startsWith openHeader := by
    rw [String.startsWith_string_iff, String.toList_append, String.toList_append, List.append_assoc]
    exact ⟨_, rfl⟩
  have right : (openHeader ++ file ++ "'").endsWith '\'' := by
    simp [String.endsWith_char_eq_getLast?]
  simp only [fileInfo, left, right, Bool.and_self, ↓reduceIte, Prod.mk.injEq, true_and]
  apply String.toList_inj.mp
  change (((openHeader ++ file ++ "'").drop openHeader.length).dropEnd 1).copy.toList = _
  rw [String.Slice.toList_copy_dropEnd, String.toList_copy_drop, String.toList_append,
    String.toList_append, List.append_assoc, ← String.length_toList (s := openHeader), List.drop_left]
  simp

theorem root_requester : requester (some "") = [("requiredBy", Json.str ".")] := rfl

theorem workspace_requester (loc : String) (member : loc ≠ "") :
    requester (some loc) = [("requiredBy", Json.str loc)] := by
  simp [requester, member]

theorem no_caller (e : Graph.Error) (path : String) (failure : Option (Nat × String)) :
    ∀ field ∈ errorFields path e {invalid := failure}, field.1 ≠ "requiredBy" := by
  intro field mem
  simp [errorFields, requester] at mem
  split at mem <;> try split at mem
  all_goals simp at mem
  all_goals grind

end Vnpm.Arborist.Log
