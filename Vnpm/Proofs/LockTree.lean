import Vnpm.Lockfile.Rebuild
import Vnpm.Lockfile.YarnTree

namespace Vnpm.Lockfile.Rebuild

open Graph

theorem metadata_link (input : Input) (n : Node) (link : n.isLink = true) :
    metadata input n = .obj [("resolved", .str (Config.Path.relative input.tree.opts.root n.realpath)),
      ("link", .bool true)] := by
  simp [metadata, link]

theorem real_root_record (input : Input) (n : Node) (same : input.base = input.tree.opts.root) :
    record input n = (n.location,metadata input n) := by
  simp [record,same]

theorem project_root_record (input : Input) (n : Node) (root : n.isRoot = true) :
    (record input n).1 = "" := by
  simp [Node.isRoot] at root
  simp [record,Node.isRoot,root]
  split <;> rfl

theorem stale_dropped (input : Input) (n : Node)
    (dep : n.isRoot = false) (unreachable : stale input.tree n = true) :
    retain input n = false := by
  simp [retain, dep, unreachable]

theorem inert_no_version_dropped (input : Input) (n : Node) (dep : n.isRoot = false)
    (failed : input.inert.contains n.location = true)
    (missing : Package.Update.truthy (n.pkg.get "version") = false) : retain input n = false := by
  simp [retain, dep, failed, missing]

theorem legacy_edge_iff (edges : List Edge) (e : Edge) :
    e ∈ legacyEdges edges ↔ e ∈ edges ∧ e.kind.isPeer = false := by
  simp [legacyEdges]

theorem missing_root (s : State) (input : Input) (missing : input.tree.node? "" = none) :
    rebuild s input = .error ⟨"EINVALIDTREE", "Missing lock root"⟩ := by
  simp [rebuild, missing]
  rfl

end Vnpm.Lockfile.Rebuild

namespace Vnpm.Lockfile.Yarn

theorem integrity_decides (prev next a b : Json)
    (left : (prev.get? "integrity").filter Package.Update.truthy = some a)
    (right : (next.get? "integrity").filter Package.Update.truthy = some b) :
    compatible prev next = (a == b) := by
  simp [compatible, compareFields, agree, left, right]

end Vnpm.Lockfile.Yarn
