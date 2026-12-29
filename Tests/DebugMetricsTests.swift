import Testing

@testable import DeskStickerUI

struct DebugMetricsTests {
    private let capacity: UInt64 = 24 * 1_073_741_824

    @Test("실제 경과 시간으로 CPU 사용률을 계산하고 조회 실패 후 기준값을 다시 잡는다")
    func cpu() {
        var value = ProcessMetrics()
        func update(_ time: Double, _ total: Double?) {
            value.update(time: time, total: total, rss: nil, capacity: capacity)
        }
        update(1, 2)
        #expect(value.cpu == "측정 중")
        update(3, 5)
        #expect(value.cpu == "150.0%")
        update(3, 6)
        #expect(value.cpu == "측정 불가")
        update(4, 5)
        #expect(value.cpu == "측정 불가")
        update(5, nil)
        #expect(value.cpu == "측정 불가")
        update(6, 7)
        #expect(value.cpu == "측정 중")
        update(7, 7)
        #expect(value.cpu == "0.0%")
    }

    @Test("CPU 조회와 독립적으로 RSS와 설치 용량 및 비율을 표시한다")
    func memory() {
        var value = ProcessMetrics()
        value.update(time: 1, total: nil, rss: 20_000_000, capacity: capacity)
        #expect(value.ram == "20.0 MB / 24 GB (0.08%)")
        value.update(time: 2, total: 1, rss: nil, capacity: capacity)
        #expect(value.ram == "측정 불가")
        #expect(ProcessMetrics.memoryText(rss: capacity / 2, capacity: capacity).hasSuffix("(50.00%)"))
        #expect(ProcessMetrics.memoryText(rss: 10_000_000, capacity: 0) == "10.0 MB")
    }

    @Test("최소 측정 간격 전에는 프레임을 누적하고 재개 시 정지 시간을 제외한다")
    @MainActor func frames() {
        let meter = FrameMeter(started: 0)
        meter.record()
        meter.sample(at: 0.49)
        #expect(meter.fps == nil)
        meter.sample(at: 0.5)
        #expect(meter.fps == 2)
        meter.record()
        meter.reset(at: 10)
        for _ in 0..<6 { meter.record() }
        meter.sample(at: 10.2)
        #expect(meter.fps == nil)
        for _ in 0..<9 { meter.record() }
        meter.sample(at: 10.5)
        #expect(meter.fps == 30)
        meter.sample(at: 11)
        #expect(meter.fps == 0)
    }

    @Test("GIF의 같은 프레임은 한 번만 세고 초기화하면 다시 센다")
    @MainActor func gifFrames() {
        let meter = FrameMeter(started: 0)
        for index in [0, 0, 1, 1, 0] { meter.recordGIF(index) }
        meter.sample(at: 1)
        #expect(meter.fps == 3)
        meter.reset(at: 2)
        meter.recordGIF(0)
        meter.sample(at: 3)
        #expect(meter.fps == 1)
    }
}

struct DebugHardwareTests {
    @Test("CPU 모델과 물리 코어 수, GPU 모델을 표시한다")
    func available() {
        let info = DebugHardware(model: "Apple M4", cores: 10, gpuName: "Apple M4")
        #expect(info.cpu == "Apple M4 (10코어)")
        #expect(info.gpu == "Apple M4")
    }

    @Test("코어 수가 없거나 유효하지 않으면 모델명만 표시한다", arguments: [nil, 0, -1] as [Int32?])
    func missingCores(_ cores: Int32?) {
        let info = DebugHardware(model: "Apple M4", cores: cores, gpuName: "Apple M4")
        #expect(info.cpu == "Apple M4")
    }

    @Test("전체 조회 실패 시 두 항목 모두 확인 불가로 표시한다")
    func unavailable() {
        let info = DebugHardware(model: nil, cores: nil, gpuName: nil)
        #expect(info.cpu == "확인 불가")
        #expect(info.gpu == "확인 불가")
    }

    @Test("CPU와 GPU 조회 실패는 각각 독립적으로 처리한다")
    func partialFailure() {
        let noGPU = DebugHardware(model: "Apple M4", cores: 10, gpuName: nil)
        #expect(noGPU.cpu == "Apple M4 (10코어)")
        #expect(noGPU.gpu == "확인 불가")
        let noCPU = DebugHardware(model: nil, cores: 10, gpuName: "Apple M4")
        #expect(noCPU.cpu == "확인 불가")
        #expect(noCPU.gpu == "Apple M4")
    }
}
