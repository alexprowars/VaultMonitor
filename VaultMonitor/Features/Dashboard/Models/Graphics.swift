import Foundation

struct GraphicsSample: Identifiable, Sendable {
    let id, name: String
    let percent, used, total, temperature: Double?

    static let snapshot = #"""
    if command -v nvidia-smi >/dev/null 2>&1; then
      timeout -k 1 2 nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>/dev/null |
        awk -F', ' 'NF==6 {print "gpu nvidia-"$1"|"$2"|"$3"|"$4"|"$5"|"$6}'
    fi
    for card in /sys/class/drm/card[0-9]*; do
      dev="$card/device"
      case "$card" in *-*) continue ;; esac
      [ -r "$dev/gpu_busy_percent" ] || [ -r "$dev/mem_info_vram_total" ] || continue
      name=$(cat "$dev/product_name" 2>/dev/null)
      [ -n "$name" ] || name="$(basename "$(readlink "$dev/driver")") $(basename "$card")"
      load=$(cat "$dev/gpu_busy_percent" 2>/dev/null)
      used=$(cat "$dev/mem_info_vram_used" 2>/dev/null)
      total=$(cat "$dev/mem_info_vram_total" 2>/dev/null)
      heat=$(cat "$dev"/hwmon/hwmon*/temp1_input 2>/dev/null | head -1)
      printf 'gpu %s|%s|%s|%s|%s|%s\n' "$(basename "$card")" "$name" "$load" "$used" "$total" "$heat"
    done
    true
    """#

    static func parse(_ raw: String) -> [Self] {
        var seen = Set<String>()
        return raw.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("gpu ") else { return nil }
            let fields = line.dropFirst(4).components(separatedBy: "|")
            guard fields.count == 6, !fields[0].isEmpty, seen.insert(fields[0]).inserted else { return nil }
            func number(_ index: Int, scale: Double = 1, limit: Double) -> Double? {
                guard let value = Double(fields[index]), value.isFinite, (0...limit).contains(value * scale) else { return nil }
                return value * scale
            }
            let nvidia = fields[0].hasPrefix("nvidia-"), unit = nvidia ? 1048576.0 : 1.0
            let used = number(3, scale: unit, limit: 1e18), total = number(4, scale: unit, limit: 1e18)
            return Self(id: fields[0], name: fields[1], percent: number(2, limit: 100), used: used,
                        total: total == 0 ? nil : total, temperature: number(5, scale: nvidia ? 1 : 0.001, limit: 170))
        }
    }
}
