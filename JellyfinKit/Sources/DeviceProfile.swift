import Foundation

/// Sagt dem Server, was die App selbst abspielen kann. Alles, was hier steht, schickt Jellyfin
/// unverändert (Direct Play). Die Listen folgen den unterstützten Formaten von AetherEngine 7.87.
struct DeviceProfile: Encodable {
    struct DirectPlay: Encodable {
        let type = "Video"
        let container: String
        let videoCodec: String
        let audioCodec: String
    }

    struct Transcoding: Encodable {
        let type = "Video"
        let context = "Streaming"
        let `protocol` = "hls"
        let container = "mp4"
        let videoCodec = "hevc,h264"
        let audioCodec = "eac3,ac3,aac"
        let maxAudioChannels = "6"
        let minSegments = 2
        let breakOnNonKeyFrames = true
    }

    struct Subtitle: Encodable {
        let format: String
        let method: String
    }

    let name = "Pluuu Player"
    let maxStreamingBitrate = DeviceProfile.maxBitrate
    let maxStaticBitrate = DeviceProfile.maxBitrate
    let directPlayProfiles = [
        DirectPlay(
            container: DeviceProfile.containers.joined(separator: ","),
            videoCodec: DeviceProfile.videoCodecs.joined(separator: ","),
            audioCodec: DeviceProfile.audioCodecs.joined(separator: ",")
        ),
    ]
    let transcodingProfiles = [Transcoding()]
    let subtitleProfiles = DeviceProfile.subtitleFormats.flatMap {
        [Subtitle(format: $0, method: "Embed"), Subtitle(format: $0, method: "External")]
    }

    /// 1 Gbit/s: praktisch unbegrenzt, passt aber noch in das Int32-Feld des Servers.
    static let maxBitrate = 1_000_000_000

    static let containers = [
        "mkv", "webm", "mp4", "m4v", "mov", "3gp", "3g2", "ts", "mpegts", "m2ts", "mts", "mpeg", "mpg", "vob",
        "avi", "divx", "ogv", "ogg", "flv", "asf", "wmv", "rm", "rmvb", "iso",
    ]

    static let videoCodecs = [
        "h264", "hevc", "av1", "vp9", "vp8", "mpeg2video", "mpeg4", "msmpeg4", "msmpeg4v1", "msmpeg4v2",
        "msmpeg4v3", "vc1", "wmv1", "wmv2", "wmv3", "flv1", "vp6", "vp6f", "h263", "theora",
        "rv10", "rv20", "rv30", "rv40", "qtrle",
    ]

    static let audioCodecs = [
        "aac", "aac_latm", "ac3", "eac3", "truehd", "mlp", "dts", "dca", "flac", "alac",
        "mp1", "mp2", "mp3", "opus", "vorbis",
        "pcm_s16le", "pcm_s16be", "pcm_s24le", "pcm_s24be", "pcm_s32le", "pcm_s32be", "pcm_f32le", "pcm_f64le",
        "pcm_u8", "pcm_alaw", "pcm_mulaw", "pcm_bluray", "pcm_dvd",
        "wmav1", "wmav2", "wmapro", "wmalossless", "cook", "amr_nb", "amr_wb",
    ]

    static let subtitleFormats = [
        "srt", "subrip", "ass", "ssa", "vtt", "webvtt", "mov_text", "pgssub", "sup", "dvdsub", "dvbsub",
    ]
}
