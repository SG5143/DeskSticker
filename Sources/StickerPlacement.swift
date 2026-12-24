import CoreGraphics

enum StickerPlacement {
    static func adjusted(_ frame: CGRect, screens: [CGRect], occupied: [CGRect] = []) -> CGRect {
        let areas = screens.filter { !$0.isEmpty && !$0.isInfinite }
        guard !frame.isEmpty, !areas.contains(where: { $0.contains(frame) }) else { return frame }

        // 가장 많이 보이는 화면을 선택하고, 화면 밖이면 가장 가까운 곳으로 이동
        func overlap(_ area: CGRect) -> CGFloat {
            let part = frame.intersection(area)
            return part.isNull ? 0 : part.width * part.height
        }
        func distance(_ area: CGRect) -> CGFloat {
            let dx = max(0, area.minX - frame.midX, frame.midX - area.maxX)
            let dy = max(0, area.minY - frame.midY, frame.midY - area.maxY)
            return dx * dx + dy * dy
        }
        guard let area = areas.max(by: {
            let a = overlap($0), b = overlap($1)
            return a == b ? distance($0) > distance($1) : a < b
        }) else { return frame }

        let scale = min(1, area.width / frame.width, area.height / frame.height)
        let width = min(area.width, max(1, frame.width * scale))
        let height = min(area.height, max(1, frame.height * scale))
        let fit = CGRect(
            x: min(max(frame.minX, area.minX), area.maxX - width),
            y: min(max(frame.minY, area.minY), area.maxY - height),
            width: width, height: height)

        // 같은 모서리로 이동한 스티커가 서로 가려지지 않도록 빈자리 확인
        let nearby = occupied.filter { $0.intersects(area) }
        guard nearby.contains(where: { $0.intersects(fit) }) else { return fit }
        var options = [CGRect]()
        for other in nearby {
            for x in [other.minX - width - 8, other.maxX + 8] {
                options.append(CGRect(x: x, y: fit.minY, width: width, height: height))
            }
            for y in [other.minY - height - 8, other.maxY + 8] {
                options.append(CGRect(x: fit.minX, y: y, width: width, height: height))
            }
        }
        func movement(_ rect: CGRect) -> CGFloat {
            let dx = rect.minX - fit.minX, dy = rect.minY - fit.minY
            return dx * dx + dy * dy
        }
        return options.filter { candidate in
            area.contains(candidate) && !nearby.contains(where: { $0.intersects(candidate) })
        }.min { movement($0) < movement($1) } ?? fit
    }
}
