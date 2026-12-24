import Lean.Data.Json
import Vnpm.Archive.GitTree

namespace Tests.GitSource

open Vnpm Vnpm.Package.GitSource Vnpm.Archive.GitTree

def probe (s : String) : Lean.Json := Id.run do
  let refs := (s.splitOn "\n").filterMap readRef
  return Lean.Json.parse (catalog refs none).render |>.toOption.getD .null

def names (s : String) : Lean.Json := Id.run do
  let [queries,raw] := s.splitOn "\n\n" | return .null
  let byName := indexRefs ((raw.splitOn "\n").filterMap readRef)
  return .arr <| ((queries.splitOn "\n").map fun key =>
    (byName[key]?.map Lean.Json.str).getD .null).toArray

def run : IO Unit := do
  let sha := String.ofList (List.replicate 40 '1')
  let .ok #[b] := records "" ("100755 blob " ++ sha ++ "       3\ta/b\nc\x00") |
    throw (IO.userError "invalid git ls-tree record")
  let body := ByteArray.mk #[0, 255, 9]
  let raw := b.header ++ body ++ ByteArray.mk #[10]
  unless b.name == "a/b\nc" && b.mode == 0o755 && b.read raw 0 == some body &&
      ((decode #[b] raw).toOption.bind fun files => files[b.name]?) == some body &&
      !(decode #[b] (raw.push 0)).isOk && (b.read (raw.extract 0 (raw.size-1)) 0).isNone &&
      (b.read (raw.set! 0 50) 0).isNone && !(decode #[b,b] (raw ++ raw)).isOk do
    throw (IO.userError "Git batch validation")
  let repo := fun url => localRepo {save := url, fetch := some url, attrs := {}}
  unless repo "file:///a%20folder/b" == some "/a folder/b" &&
      (repo "https://host/").isNone && (repo "file://host/repo").isNone &&
      (repo "file:///x%00z").isNone && !(safeRef "--config") && !(safeRef "x..y") &&
      (folder {subdir := some "/../test"}).isNone && (relative "a" "ab/foo").isNone &&
      (relative "a" "a/../b").isNone && (relative "a" "a/.git/config").isNone &&
      !verify (String.ofList (List.replicate 40 '2')) b.hash &&
      !(records "" ("160000 commit " ++ sha ++ " -\tsub\x00")).isOk do
    throw (IO.userError "Git source boundaries")
  let id2 := String.ofList (List.replicate 40 '2')
  let id3 := String.ofList (List.replicate 40 '3')
  let refs := [Ref.mk "HEAD" id2, ⟨"refs/heads/latest", id2⟩,
    ⟨"refs/pull/7/head", id3⟩, ⟨"refs/pull/7/merge", id2⟩, ⟨"refs/tags/latest", id3⟩,
    ⟨"refs/tags/latest^{}",sha⟩, ⟨"refs/tags/v1.0.0",sha⟩, ⟨"refs/tags/v2.0.0",id2⟩]
  let index := indexRefs refs
  let tags := (catalog refs none).get "dist-tags"
  unless index["latest"]? == some sha && index["refs/heads/latest"]? == some id2 &&
      index["refs/tags/latest"]? == some sha && index["latest^{}"]?.isNone &&
      index["pull/7"]? == some id3 && index["pull/7/merge"]? == some id2 &&
      index["pull/7/head"]?.isNone && tags.text "latest" == "1.0.0" && tags.text "HEAD" == "2.0.0" do
    throw (IO.userError "Git reference aliases, raw names and tag peeling")
  IO.println "Git ref, batch object framing, subdirectory and commit checks passed."

end Tests.GitSource
