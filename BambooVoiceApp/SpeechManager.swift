import Foundation
import AVFoundation

/// 只负责录音（不使用 iOS 系统语音识别），录音文件交给云端 Whisper 识别+整理
class SpeechManager: NSObject, ObservableObject, AVAudioRecorderDelegate {
    private var recorder: AVAudioRecorder?
    private var audioURL: URL?
    @Published var isRecording = false
    @Published var errorMessage = ""

    func requestPermission() {
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }

    func start() {
        guard !isRecording else { return }
        errorMessage = ""
        let session = AVAudioSession.sharedInstance()
        if session.recordPermission != .granted {
            session.requestRecordPermission { [weak self] ok in
                DispatchQueue.main.async {
                    if ok { self?.start() }
                    else { self?.errorMessage = "请允许麦克风权限：设置→隐私→麦克风" }
                }
            }
            return
        }
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)

            let fileName = "voice_\(Int(Date().timeIntervalSince1970)).m4a"
            let path = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(fileName)
            audioURL = path
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            recorder = try AVAudioRecorder(url: path, settings: settings)
            recorder?.delegate = self
            recorder?.record()
            isRecording = true
        } catch {
            errorMessage = "启动录音失败：\(error.localizedDescription)"
        }
    }

    /// 松手停止，回调录音文件地址
    func stop(completion: @escaping (URL?) -> Void) {
        guard isRecording else { return }
        recorder?.stop()
        isRecording = false
        DispatchQueue.main.async { completion(self.audioURL) }
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if !flag { errorMessage = "录音失败，请重试" }
    }
}
