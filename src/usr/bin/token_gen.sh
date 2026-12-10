#!/bin/sh
# zone-captive: Batch token generator CLI (token_gen.sh)

set -eu

LIB_DIR="${ZC_LIB_DIR:-/usr/lib/zone-captive}"
STAGE_MODE="true"
CSV_PATH=""
TOK_LEN="10"

usage() {
	cat <<'EOF'
Usage: token_gen.sh [OPTIONS] <qty>:<days> [<qty>:<days> ...]

Generate cryptographically secure access tokens in batches.
Tokens remain inactive (no expiration clock) until first activation.

Options:
  --stage           Stage generated tokens in RAM (default; commit via 'zone-captive apply')
  --commit          Commit generated tokens to flash in one atomic write
  --csv <path>      Export generated tokens to a CSV file
  --length <N>      Token character length (default: 10, min: 6, max: 32)
  -h, --help        Show this help message

Examples:
  token_gen.sh --stage --csv /tmp/tokens.csv 10:5 20:15 50:30
  token_gen.sh --commit --csv /tmp/tokens.csv 5:7
EOF
}

SPECS_JSON=""
while [ $# -gt 0 ]; do
	case "$1" in
		--stage)
			STAGE_MODE="true"
			shift
			;;
		--commit)
			STAGE_MODE="false"
			shift
			;;
		--csv)
			[ $# -ge 2 ] || { echo "Error: --csv requires a path" >&2; exit 1; }
			CSV_PATH="$2"
			shift 2
			;;
		--length)
			[ $# -ge 2 ] || { echo "Error: --length requires a number" >&2; exit 1; }
			TOK_LEN="$2"
			shift 2
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			case "$1" in
				*:*)
					qty="${1%%:*}"
					days="${1##*:}"
					case "$qty" in ''|*[!0-9]*) echo "Error: invalid quantity '$qty'" >&2; exit 1 ;; esac
					case "$days" in ''|*[!0-9]*) echo "Error: invalid days '$days'" >&2; exit 1 ;; esac
					[ "$qty" -ge 1 ] && [ "$days" -ge 1 ] || { echo "Error: qty and days must be >= 1" >&2; exit 1; }
					entry="{\"qty\":$qty,\"days\":$days}"
					if [ -z "$SPECS_JSON" ]; then
						SPECS_JSON="$entry"
					else
						SPECS_JSON="$SPECS_JSON,$entry"
					fi
					shift
					;;
				*)
					echo "Error: unknown argument '$1'" >&2
					usage >&2
					exit 1
					;;
			esac
			;;
	esac
done

if [ -z "$SPECS_JSON" ]; then
	echo "Error: at least one <qty>:<days> specification is required" >&2
	usage >&2
	exit 1
fi

export ZC_SPECS_JSON="[$SPECS_JSON]"
export ZC_STAGE_MODE="$STAGE_MODE"
export ZC_CSV_PATH="$CSV_PATH"
export ZC_TOK_LEN="$TOK_LEN"

exec ucode -L "$LIB_DIR" -e '
import * as fs from "fs";
import * as te from "token_engine";

let specs = json(getenv("ZC_SPECS_JSON"));
let stage = (getenv("ZC_STAGE_MODE") == "true");
let csv_path = getenv("ZC_CSV_PATH") || "";
let tok_len = int(getenv("ZC_TOK_LEN") || 10);

let res = te.generate_batch(specs, { stage: stage, length: tok_len });
if (!res || !res.ok) {
	warn("Error generating tokens: " + (res ? res.error : "unknown") + "\n");
	exit(1);
}

if (csv_path != "") {
	let fp = fs.open(csv_path, "w", 0600);
	if (!fp) {
		warn("Error opening CSV file: " + csv_path + "\n");
		exit(1);
	}
	fp.write("token_id,token_secret,days,batch_id,created_at\n");
	for (let t in res.tokens) {
		fp.write(sprintf("%s,%s,%d,%s,%d\n", t.id, t.secret, t.days, t.batch_id, t.created_at));
	}
	fp.flush();
	fp.close();
}

printf("Batch ID : %s\n", res.batch_id);
printf("Mode     : %s\n", res.staged ? "STAGED IN RAM (run \"zone-captive apply\" to commit to flash)" : "COMMITTED TO FLASH");
printf("Total    : %d tokens\n", res.count);
if (csv_path != "")
	printf("CSV File : %s\n", csv_path);
printf("\n%-18s %-14s %-6s\n", "TOKEN_ID", "SECRET", "DAYS");
printf("%-18s %-14s %-6s\n", "------------------", "--------------", "------");
for (let t in res.tokens) {
	printf("%-18s %-14s %-6d\n", t.id, t.secret, t.days);
}
'
