import Vnpm.Api.ArbIsolatedKey

namespace Vnpm.Api.ArbIsolatedKey
open Install.Isolated

theorem repeat_stops (lookup : String → Option KeyEntry) (loc path : String)
    (rows : Rows) (fuel : Nat) (seen : rows.seen.contains loc = true) :
    visitUsing lookup loc path rows fuel = .ok rows := by
  rw [visitUsing.eq_def]
  simp [seen]
  rfl

theorem depth_limit (lookup : String → Option KeyEntry) (loc path : String)
    (rows : Rows) (new : rows.seen.contains loc = false) :
    visitUsing lookup loc path rows 0 =
      .error ⟨"EINVALIDTREE","Store traversal exceeded inventory"⟩ := by
  rw [visitUsing.eq_def]
  simp [new]
  rfl

theorem missing (lookup : String → Option KeyEntry) (loc path : String) (rows : Rows)
    (fuel : Nat) (new : rows.seen.contains loc = false) (absent : lookup loc = none) :
    visitUsing lookup loc path rows (fuel+1) =
      .error ⟨"EINVALIDTREE","Missing store dependency " ++ loc⟩ := by
  rw [visitUsing.eq_def]
  simp [new,absent]
  rfl

theorem leaf (lookup : String → Option KeyEntry) (loc path label source : String)
    (rows : Rows) (fuel : Nat) (new : rows.seen.contains loc = false)
    (present : lookup loc = some ⟨label,source,[]⟩) :
    visitUsing lookup loc path rows (fuel+1) =
      .ok ⟨rows.seen.insert loc, rows.lines.push (path ++ label ++ source)⟩ := by
  rw [visitUsing.eq_def]
  simp [new,present]
  rfl

theorem render_permutation (rows : Rows) :
    ∃ sorted, sorted.Perm rows.lines.toList ∧ rows.render = String.intercalate "," sorted := by
  exact ⟨_, List.mergeSort_perm _ _, rfl⟩

theorem cli_traversal (g : View) (loc : String) (output : WalkRows ProxyRef)
    (run : visitUsing (entryAt g) (start g loc) "" {} (g.tree.nodes.size * 2) = .ok output) :
    keyText g loc = .ok output.render := by
  simp [keyText,visit,run]
  rfl

theorem decode_item (name version source patch : String) (keys : List String) :
    item (.arr [.str name,.str version,.str source,.str patch,.arr (keys.map Json.str)]) =
      some ⟨name ++ "@" ++ version,"::" ++ source ++ ("::patch:" ++ patch),keys⟩ := by
  have h : (keys.map Json.str).mapM Json.string? = some keys := by
    induction keys with
    | nil => rfl
    | cons k rest ih => simp [List.mapM_cons,Json.string?,ih]
  simp [item,h,keyId,keySource]

theorem complete_text (rows : List KeyEntry) (value : Json) (ok : text rows = .ok value) :
    let entries : Graph.Map KeyEntry :=
      .ofList (rows.zipIdx.map fun (row,i) => (toString i,row))
    ∃ result, visitUsing (fun key => entries[key]?) "0" "" {} rows.length = .ok result ∧
      result.seen.size = rows.length ∧ value = .str result.render := by
  dsimp only
  unfold text at ok
  simp only at ok
  split at ok
  · rename_i output h
    refine ⟨output,h,?_⟩
    split at ok
    · contradiction
    · rename_i width
      simp at width
      exact ⟨width, (Except.ok.inj ok).symm⟩
  · contradiction

theorem reject_width (name version encoded : String) (digest : ByteArray) (patched : Bool)
    (decoded : Binary.decode64 encoded = some digest) (width : digest.size ≠ 16) :
    plan (.arr [.str "key",.str name,.str version,.bool patched,.str encoded]) = .error invalid := by
  simp [plan,key,decoded,width]
  rfl

theorem reject_encoding (name version encoded : String) (patched : Bool)
    (bad : Binary.decode64 encoded = none) :
    key name version patched encoded = .error invalid := by
  simp [key,bad]
  rfl

theorem wire_key (name version encoded : String) (digest : ByteArray) (patched : Bool)
    (decoded : Binary.decode64 encoded = some digest) (width : digest.size = 16) :
    plan (.arr [.str "key",.str name,.str version,.bool patched,.str encoded]) =
      .ok (.str (name ++ "@" ++ version ++ "-" ++ token digest ++ (if patched then "+patch" else ""))) := by
  simp [plan,key,decoded,width]
  rfl

theorem cli_key (g : View) (n : Graph.Node) (encoded : String) (digest : ByteArray)
    (decoded : Binary.decode64 encoded = some digest) (width : digest.size = 16) :
    plan (.arr [.str "key",.str (package n),
      .str (if n.isRoot || g.isMember n.location then "undefined" else n.version),
      .bool (g.opts.patches.byLocation.contains n.location),.str encoded]) =
      .ok (.str (storageKey g n digest)) := by
  rw [wire_key _ _ _ _ _ decoded width]
  cases h : n.location.isEmpty <;> cases m : g.isMember n.location <;>
    simp [storageKey,renderKey,identifier,labelFor,start,Graph.Node.isRoot,keyId,h,m]

end Vnpm.Api.ArbIsolatedKey
