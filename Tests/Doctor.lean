import Lean.Data.Json
import Vnpm.Doctor.Permission

namespace Tests.Doctor

open Vnpm Vnpm.Doctor

def probe (v : String) : Lean.Json := Id.run do
  let .ok j := Json.parse v | return .null
  let latest := nodeVersion (j.text "current") (j.get "data")
  let result := match latest with
    | .ok text => Lean.toJson (true, text)
    | .error text => Lean.toJson (false, text)
  let selected := actions ((j.get "params").items.filterMap Json.string?) (j.get "windows" == .bool true)
  return .arr #[result, Lean.toJson (selected.map Check.title)]

def run : IO Unit := do
  -- test/lib/commands/doctor.js: owner, missing directories, modes and failed readdir.
  let req : Requirement := ⟨"/p", true, 7, true⟩
  unless issues req "/p" {missing := true} == [] &&
      issues req "/p" {owned := false} == [⟨"warn", "should be owner of /p"⟩] &&
      issues req "/p" {denied := true} ==
        [⟨"error", "Missing permissions on /p (expect: readable, writable, executable)"⟩] &&
      issues req "/p" {readError := true} == [⟨"warn", "error reading directory /p"⟩] &&
      issues req "/p" {statError := true} == [⟨"warn", "error getting info for /p"⟩] &&
      issues {req with own := false} "/p" {owned := false} == [] do
    throw (IO.userError "doctor permission issues")
  unless actions ["ping","connection","registry"] false == [.ping,.registry] &&
      actions ["cache","permissions"] true == [] &&
      actions ["environment","unknown"] false == [.git,.bin] &&
      (registry "https://registry.npmjs.org/").isOk && !(registry "http://localhost/").isOk do
    throw (IO.userError "doctor groups or default registry")
  let cfg := Config.Layers.set {} .user {bindings := [
    ("cache", .text "/a"), ("otp", .text "sample"), ("//nodejs.org/:_authToken", .text "sample")]}
  unless (nodeConfig cfg).string "cache" == "/a" && (nodeConfig cfg).get "otp" == none &&
      (nodeConfig cfg).get "//nodejs.org/:_authToken" == none do
    throw (IO.userError "doctor release index credentials")

end Tests.Doctor
