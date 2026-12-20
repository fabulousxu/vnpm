"""pacote RegistryFetcher.manifest plus npm fund's registry fallback, via fake viewer only."""

import json
from urllib.parse import unquote

from check_data import check_values
from check_fund import viewer_case
from check_ls import files
from check_view import packument
from mock_registry import Reply


def samples():
    for spec in ["p", "p@", "p@^1", "p@2.0.0", "p@old", "alias@npm:p@1", "alias@npm:@org/p", "p@^9"]:
        name = "@org/p" if "@org" in spec else "p"
        for dist in [None, {}, {"shasum": "00" * 20}, {"tarball": "https://example.invalid/p.tgz"},
                     {"shasum": "fa" * 20, "tarball": "https://example.invalid/p.tgz"},
                     {"shasum": "ff" * 20, "integrity": "sha512-YWJj", "signatures": [{"keyid": "x"}],
                      "attestations": {"url": "https://example.invalid/attestation"}},
                     {"integrity": "sha384-YWJj sha256-ZGVm sha384-YWJj?foo"}]:
            doc = packument(name)
            doc["time"] = {"2.0.0": "2023-03-03T04:05:06.123Z"}
            for m in doc["versions"].values():
                del m["dist"]
                if dist is not None:
                    m["dist"] = dist
                m.update(funding="https://fund.invalid", _custom="kept", bin="cli.js",
                         scripts={"test": "do not run", "invalid": 1}, optionalDependencies={"aa": "2"})
            yield json.dumps({"spec": spec, "doc": doc})


def check_manifests(npm, env, binary):
    check_values(npm, env, binary, "registryManifest", list(samples()), """
      const Fetcher = require('pacote/lib/fetcher.js')
      Promise.all(inputs.map(async input => {
        const {spec, doc} = JSON.parse(input)
        const fetcher = Fetcher.get(spec, {offline: true})
        fetcher.packument = async () => doc
        try { return ['ok', JSON.stringify(await fetcher.manifest())] }
        catch (e) { return [e.code, e.message] }
      })).then(results => console.log(JSON.stringify(results)))
    """)


def funding_doc(name):
    doc = packument(name)
    doc["time"] = {"2.0.0": "2024-03-10T00:00:00Z", "1.2.0": "2014-02-20T12:00:00Z"}
    for version, m in doc["versions"].items():
        m["funding"] = "https://fund.invalid/" + name + "/" + version
    return doc


def route(url, method, path, headers, data):
    return Reply(funding_doc(unquote(path.split("/")[-1])))


def cases():
    for spec in ["p", "p@1", "p@^1.1", "p@old", "p@2.0.0", "p@999", "@org/p", "a@npm:p", "a@npm:@org/p@1"]:
        for flags in ["--no-browser", "--json --no-browser", "", "--which=2", "--offline --no-browser"]:
            yield viewer_case(f"fund {spec} {flags}", {}), route
    for flags in ["--tag=old", "--before=2018-01-01", "--before=2018-01-01 --min-release-age-exclude=p",
                  "--prefer-online", "--prefer-offline", "--json --no-browser", "--which=0"]:
        yield viewer_case(f"fund p {flags}", {}), route
    for funding in [None, "https://local.invalid/", ["bad", "https://example.invalid/a b"]]:
        for version in ["1.0.0", "invalid"]:
            data = files({"": {"dependencies": {"p": "*"}},
                          "node_modules/p": {"name": "p", "version": version, "funding": funding}})
            yield viewer_case("fund p@2", data), route
    multiple = funding_doc("p")
    multiple["versions"]["2.0.0"]["funding"] = [
        {"type": "collective", "url": "https://fund.invalid/a"}, "https://fund.invalid/b"]
    for flags in ["", "--which=1", "--which=2 --json --no-browser", "--which=3"]:
        yield viewer_case(f"fund p {flags}", {}), Reply(multiple)
    for reply in [Reply(packument()), Reply({}), Reply(b"bad"),
                  Reply(b"bad", headers={"npm-notice": "hello", "cache-control": "no-store"}),
                  Reply({"error": "oops"}, 403, {"npm-notice": "hello", "cache-control": "no-store"}),
                  Reply(funding_doc("p"), headers={"npm-notice": "hello", "cache-control": "no-store"}),
                  Reply(funding_doc("p"), headers={"cache-control": "public,max-age=300"})] + [
                      Reply({"error": "oops"}, status) for status in [401, 403, 404, 429, 500]]:
        for flags in ["", "--json --no-browser"]:
            yield viewer_case(f"fund p {flags}", {}), reply
