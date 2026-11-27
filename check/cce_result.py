"""JSON result format shared by the check scripts."""

import json
import sys


FACT_FIELDS = ("key", "source", "expected", "observed", "result")


def emit_result(code, status, reason, summary, items):
    result = {
        "schema_version": 1,
        "code": code,
        "status": status,
        "reason_code": reason,
        "evidence": summary,
        "evidence_items": [dict(zip(FACT_FIELDS, item)) for item in items],
    }
    output = json.dumps(result, ensure_ascii=False) + "\n"
    sys.stdout.buffer.write(output.encode("utf-8", errors="backslashreplace"))


if __name__ == "__main__":
    code, status, reason, summary, *values = sys.argv[1:]
    width = len(FACT_FIELDS)
    emit_result(code, status, reason, summary, [
        values[index:index + width] for index in range(0, len(values), width)
    ])
