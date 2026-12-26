"""Observe test/lib/utils/audit-error.js at the proc-log boundary."""

import json

from check_data import check_values


ORACLE = r"""
const auditError = require('./lib/utils/audit-error.js')
const results = inputs.map(raw => {
  const { command, json, error, buffer } = JSON.parse(raw)
  if (buffer) error.body = Buffer.from(error.body)
  const events = []
  const log = (...args) => events.push(['log', ...args])
  const output = (kind, value) => events.push(['output', kind,
    kind === 'buffer' ? JSON.stringify(value, null, 2) : value])
  process.on('log', log)
  process.on('output', output)
  try {
    const result = auditError({command, flatOptions: {json}}, error ? {error} : {})
    return [result, null, events]
  } catch (e) {
    if (typeof e !== 'string') throw e
    return [null, e, events]
  } finally {
    process.off('log', log)
    process.off('output', output)
  }
})
process.stdout.write(JSON.stringify(results))
"""


def cases():
    # Preserve the original string status and header arrays. HTTP responses
    # from the CLI have numeric status codes and their own attempt header.
    for cmd in ("install", "ci", "audit"):
        for as_json in (False, True):
            row = {"command": cmd, "json": as_json}
            yield json.dumps(row)
            bodies = ["body error text", "first\nsecond", "body"]
            if as_json:
                bodies.extend([{"response": "body"}, {"lines": ["a", "b"]}, None])
            for body in bodies:
                for status in ("420", 420):
                    for headers in ({"head": ["ers"]}, {"head": ["a", "b"], "more": ["c"]}):
                        uri = "https://username:password@example.com/not/a/registry" if as_json else (
                            "https://example.com/not/a/registry")
                        err = {"message": "message", "method": "POST", "uri": uri, "headers": headers,
                               "statusCode": status, "body": body}
                        yield json.dumps(row | {"error": err, "buffer": isinstance(body, str)})


def check_audit_error(npm, env, binary):
    check_values(npm, env, binary, "auditError", list(cases()), ORACLE, deny_tcp=True)
