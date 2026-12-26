"""passes stdin on to stdout and says on stderr how far it is:  meter.py <total bytes> <what>"""
import sys

total, what = int(sys.argv[1]), sys.argv[2]
done, last = 0, -1
print(f"@label {what}", file=sys.stderr, flush=True)
while True:
    block = sys.stdin.buffer.read(1 << 20)
    if not block:
        break
    sys.stdout.buffer.write(block)
    done += len(block)
    if done * 100 // total != last:
        last = done * 100 // total
        print(f"@percent {last}", file=sys.stderr, flush=True)
sys.stdout.buffer.flush()
