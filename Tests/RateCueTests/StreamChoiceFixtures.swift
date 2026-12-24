// SPDX-License-Identifier: GPL-3.0-only

/// The records Music logged for one item on macOS 27.3, captured 2026-12-18, piece by piece as the log
/// gave them. They carry no track metadata: the addresses and stream identifiers are Music's own.
///
/// Music prepared the item at 10:26:39 while its estimate of the connection was low, and chose the
/// 48 kHz stream. The item began to play at 10:30:36, and at 10:30:41 Music switched it to the 96 kHz
/// stream, which its decoder reported at 10:30:49.
enum StreamChoiceFixtures {
    /// The record of 10:26:39.342: the `StartupScore` filter removed the 96 kHz stream.
    static let chosenAtPreparation: [String] = [
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
<FigAlternateSelectionBoss:0x761ca3ea00 [filterCount 20] [alternateCount 5] [filteredAlternateCount 1] [mediaSelectionArrayCount 1]>
  Monitors:
  {
    [FigAlternateFilterMonitorForHDCP currentMaxProtectedHDCPLevel:-1 currentEPM:(null)]
    [FigAlternateFilterMonitorForNotification<0x761c854380> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <PreferredVideoFormat:0x76080c6290> priority:800]]
    [FigAlternateFilterMonitorForNotification<0x761c857980> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <FrameRateBucketCap:0x760840d110> priority:700]]
    [FigAlternateFilterMonitorForNotification<0x7618d52980> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <SupportedVideoRange:0x7608accbd0> priority:1000]]
    [FigAlternateFilterMonitorForNotification<0x760d079d80> "PowerStateChanged" state:0 currentFilter:(null)]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    [FigAlternateFilterMonitorForNotification<0x760d079c80> "StreamingRestrictions_RestrictionsChanged" state:0 currentFilter:(null)]
    [FigAlternateFilterMonitorForPlaybackBitrate lastMeasuredBitrate:0 ]
  }
  Filters:
  {
    To decode base64 encoded filter output, run:
    % B64="ENCODEDVALUE";python3 -c"import base64,sys;n=int.from_bytes(base64.b64decode(sys.argv[1]),'little');print([i for i in range(0,n.bit_length())if 0!=(n&(1<<i))])" $B64
    Hw==      5 ->  5: [FigSimpleAlternateFilter <AllowedCPC:0x7608aa3800> priority:1000 systemCPC:0x3]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <MediaValidation:0x7608aa3b80> priority:1000 allowUnknownCodecs:NO]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SupportedAudioFormat:0x7607d1ed10> priority:1000 ac3IsDecodable:YES ec3IsDecodable:YES atmosIsDecodable:NO, ac3CanPassthrough:NO ec3CanPassthrough:NO, atmosCanPassthrough:NO]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SuppressDoVi5Stereo:0x7608aefaa0> priority:1000]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <MediaValidationForStereoVideo:0x7608aee3e0> priority:1000 context:true]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SuppressDoVi20Mono:0x7608aef560> priority:1000]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SupportedVideoRange:0x7608accbd0> priority:1000 mode:[SDR]]
    Hw==      5 ->  5: [FigMediaSelectionAudibleAlternateFilter <MediaSelectionAudible: 0x761c42a190> priority: 950 persistentIDs: 0]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <ScanModePreference:0x7608aee760> priority:881 contiguous]
                       [FigAlternateFilterTreeFilter <VideoLayoutPreference:0x761b825f00> priority:880]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <VideoLayoutPreferenceMain:0x7608aef720> priority:880 lowestplayable:Passthru]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <VideoLayoutPreferenceDisc:0x7608aef870> priority:880 lowestplayable:Passthru]
                       [FigAlternateFilterTreeFilter <AdvisoryDeviceCapabilityFilterTree:0x761b827b80> priority:879]
    Hw==      5 ->  5: |--> Leaf: [FigHDCPAlternateFilter <HDCP: 0x7607350550> priority: 879 hdcp0:Unknown hdcp1:Unknown]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <AOCP:0x76080c7090> priority:879 aocp:0]
    Hw==      5 ->  5: [PassthroughFilter <EligibleCandidatesForPlaybackPassThrough: 0x760935ac60> priority: 877 Total Alternate 5]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferVideoCodecsWithHardwareDecode:0x7608aec5b0> priority:876 context:<CFData 1 bytes 00>]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferredVideoFormat:0x76080c6290> priority:800 preferredRange:SDR preferredFormat:Maximum]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
                       [FigAlternateFilterTreeFilter <CombinedAudioPreference:0x761b826780> priority:760]
                       |--> Leaf: [FigAlternateFilterTreeFilter <ImmersiveAudioFilterTree:0x761b826680> priority:760]
    Hw==      5 ->  5: |          |--> Leaf: [FigSimpleAlternateFilter <EligibleLosslessAudio:0x76080c61b0> priority:760]
    AA==      5 ->  0: |          |--> Leaf: [FigSimpleAlternateFilter <ImmersiveAudioPreference:0x76080c5ff0> priority:760 channel usage:Immersive]
                       |          |--> Leaf: [FigSimpleAlternateFilter <PreferredAudioFormat:0x76080c4620> priority:750 preferredFormat:Maximum preferredMixableNumberOfChannels:2 ac3CanPassthrough:NO ec3CanPassthrough:NO atmosCanPassthrough:NO preferLossyEncodings:NO sampleRateContraints:none]
                       |          |~~> Fall: [FigAlternateFilterTreeFilter <StereoAudioFilterTree:0x761b8244c0> priority:760]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <EligibleLosslessAudio:0x76080c4af0> priority:760]
    Hw==      5 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <ImmersiveAudioPreference:0x76080c50a0> priority:760 channel usage:Unknown]
    Hw==      5 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <PreferredAudioFormat:0x76080c7f70> priority:750 preferredFormat:Maximum preferredMixableNumberOfChannels:2 ac3CanPassthrough:NO ec3CanPassthrough:NO atmosCanPassthrough:NO preferLossyEncodings:NO sampleRateContraints:none]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <FrameRateBucketCap:0x760840d110> priority:700 framerateBucketCap:60fpsBucket]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferBestFormatForVideoRange:0x7608aceae0> priority:700 videoRange:SDR bestFormat:Unknown]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferExclusiveAudioPassthrough:0x7607d1ec30> priority:639 context:<CFData 4 bytes 00000000>]
    Hw==      5 ->  5: [PassthroughFilter <PlayerPassThroughFilter: 0x76073512c0> priority: 625 Total Alternate 5]
                       [FigAlternateFilterTreeFilter <BitrateFilterTree:0x761b827300> priority:600]
    Hw==      5 ->  5: |--> Leaf: [PassthroughFilter <MonitorPassThoughFilter: 0x760921fa20> priority: 601 Total Alternate 5]
    HQ==      5 ->  4: |--> Leaf: [FigSimpleAlternateFilter <StartupScore:0x7608ace4c0> priority:555 AudioOnly hasAudioScore]
    HQ==      4 ->  4: |--> Leaf: [FigSimpleAlternateFilter <HighestRankingScore:0x760957ba30> priority:460]
    BA==      4 ->  1: |--> Leaf: [FigSimpleAlternateFilter <FinalSelectionHighestBitRate:0x7607fc01c0> priority:200]
  }
  Alternates:
  {
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    <FigAlternate( 0):[0x761ba7aa80] [Peak/Avg 267508/264428] [AudioOnly] [AudioGroup audio-stereo-256] [mp4a.40.2] [StableID ehge70qt9]>
    <FigAlternate( 1):[0x761ba7ad00] [Peak/Avg 3343118/3236423] [AudioOnly] [AudioGroup audio-alac-stereo-96000-24] [alac] [StableID 88s6xnk2h]>
    <FigAlternate( 2):[0x761ba7af80] [Peak/Avg 1892549/1793886] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] [StableID z1n2tq8f3]>
    <FigAlternate( 3):[0x761ba7b200] [Peak/Avg 138290/133095] [AudioOnly] [AudioGroup audio-stereo-128] [mp4a.40.2] [StableID tiii6pdzj]>
    <FigAlternate( 4):[0x761ba7b480] [Peak/Avg 74281/70278] [AudioOnly] [AudioGroup audio-HE-stereo-64] [mp4a.40.5] [StableID ccohm5ows]>
  }
  Filtered Alternates[1]:
  {
    <FigAlternate( 2):[0x761ba7af80] [Peak/Avg 1892549/1793886] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] [StableID z1n2tq8f3]>
  }
LOG COMPLETE
"""#,
    ]

    /// The selection Music logged a millisecond after that record.
    static let selectionAtPreparation = #"""
<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: fpfs_ReportVariantSwitchStart: [0x760d49a000]: <0x7619992000> I/VZU.01: (131): starting switch up from [<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 2):[0x761ba7af80] [Peak/Avg 1892549/1793886] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] [StableID z1n2tq8f3]>]
"""#

    /// The record of 10:30:41.493, when Music stepped up: no `StartupScore` filter, and no list of the
    /// streams on offer.
    static let chosenAtStepUp: [String] = [
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
<FigAlternateSelectionBoss:0x761ca3ea00 [filterCount 21] [alternateCount 5] [filteredAlternateCount 1] [mediaSelectionArrayCount 1]>
  Monitors:
  {
    [FigAlternateFilterMonitorForHDCP currentMaxProtectedHDCPLevel:-1 currentEPM:(null)]
    [FigAlternateFilterMonitorForNotification<0x761c854380> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <PreferredVideoFormat:0x76080c6290> priority:800]]
    [FigAlternateFilterMonitorForNotification<0x761c857980> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <FrameRateBucketCap:0x760840d110> priority:700]]
    [FigAlternateFilterMonitorForNotification<0x7618d52980> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <SupportedVideoRange:0x7608accbd0> priority:1000]]
    [FigAlternateFilterMonitorForNotification<0x760d079d80> "PowerStateChanged" state:0 currentFilter:(null)]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    [FigAlternateFilterMonitorForNotification<0x760d079c80> "StreamingRestrictions_RestrictionsChanged" state:0 currentFilter:(null)]
    [FigAlternateFilterMonitorForPlaybackBitrate lastMeasuredBitrate:83099255 ]
  }
  Filters:
  {
    To decode base64 encoded filter output, run:
    % B64="ENCODEDVALUE";python3 -c"import base64,sys;n=int.from_bytes(base64.b64decode(sys.argv[1]),'little');print([i for i in range(0,n.bit_length())if 0!=(n&(1<<i))])" $B64
    Hw==      5 ->  5: [FigSimpleAlternateFilter <AllowedCPC:0x7608aa3800> priority:1000 systemCPC:0x3]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <MediaValidation:0x7608aa3b80> priority:1000 allowUnknownCodecs:NO]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SupportedAudioFormat:0x7607d1ed10> priority:1000 ac3IsDecodable:YES ec3IsDecodable:YES atmosIsDecodable:NO, ac3CanPassthrough:NO ec3CanPassthrough:NO, atmosCanPassthrough:NO]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SuppressDoVi5Stereo:0x7608aefaa0> priority:1000]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <MediaValidationForStereoVideo:0x7608aee3e0> priority:1000 context:true]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SuppressDoVi20Mono:0x7608aef560> priority:1000]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <SupportedVideoRange:0x7608accbd0> priority:1000 mode:[SDR]]
    Hw==      5 ->  5: [FigMediaSelectionAudibleAlternateFilter <MediaSelectionAudible: 0x761c42a190> priority: 950 persistentIDs: 0]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <VideoLayoutPinning:0x7606ecc9a0> priority:883 collection NONE/MONO/RECT]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <ScanModePreference:0x7607fd10a0> priority:881 contiguous]
                       [FigAlternateFilterTreeFilter <VideoLayoutPreference:0x761b825f00> priority:880]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <VideoLayoutPreferenceMain:0x7608aef720> priority:880 lowestplayable:Passthru]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <VideoLayoutPreferenceDisc:0x7608aef870> priority:880 lowestplayable:Passthru]
                       [FigAlternateFilterTreeFilter <AdvisoryDeviceCapabilityFilterTree:0x761b827b80> priority:879]
    Hw==      5 ->  5: |--> Leaf: [FigHDCPAlternateFilter <HDCP: 0x7607350550> priority: 879 hdcp0:Unknown hdcp1:Unknown]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <AOCP:0x76080c7090> priority:879 aocp:0]
    Hw==      5 ->  5: [PassthroughFilter <EligibleCandidatesForPlaybackPassThrough: 0x760935ac60> priority: 877 Total Alternate 5]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferVideoCodecsWithHardwareDecode:0x7608aec5b0> priority:876 context:<CFData 1 bytes 00>]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferredVideoFormat:0x76080c6290> priority:800 preferredRange:SDR preferredFormat:Maximum]
                       [FigAlternateFilterTreeFilter <CombinedAudioPreference:0x761b826780> priority:760]
                       |--> Leaf: [FigAlternateFilterTreeFilter <ImmersiveAudioFilterTree:0x761b826680> priority:760]
    Hw==      5 ->  5: |          |--> Leaf: [FigSimpleAlternateFilter <EligibleLosslessAudio:0x76080c61b0> priority:760]
    AA==      5 ->  0: |          |--> Leaf: [FigSimpleAlternateFilter <ImmersiveAudioPreference:0x76080c5ff0> priority:760 channel usage:Immersive]
                       |          |--> Leaf: [FigSimpleAlternateFilter <PreferredAudioFormat:0x76080c4620> priority:750 preferredFormat:Maximum preferredMixableNumberOfChannels:2 ac3CanPassthrough:NO ec3CanPassthrough:NO atmosCanPassthrough:NO preferLossyEncodings:NO sampleRateContraints:none]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
                       |          |~~> Fall: [FigAlternateFilterTreeFilter <StereoAudioFilterTree:0x761b8244c0> priority:760]
    Hw==      5 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <EligibleLosslessAudio:0x76080c4af0> priority:760]
    Hw==      5 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <ImmersiveAudioPreference:0x76080c50a0> priority:760 channel usage:Unknown]
    Hw==      5 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <PreferredAudioFormat:0x76080c7f70> priority:750 preferredFormat:Maximum preferredMixableNumberOfChannels:2 ac3CanPassthrough:NO ec3CanPassthrough:NO atmosCanPassthrough:NO preferLossyEncodings:NO sampleRateContraints:none]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <FrameRateBucketCap:0x760840d110> priority:700 framerateBucketCap:60fpsBucket]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferBestFormatForVideoRange:0x7608aceae0> priority:700 videoRange:SDR bestFormat:Unknown]
    Hw==      5 ->  5: [FigSimpleAlternateFilter <PreferExclusiveAudioPassthrough:0x7607d1ec30> priority:639 context:<CFData 4 bytes 00000000>]
    Hw==      5 ->  5: [PassthroughFilter <PlayerPassThroughFilter: 0x76073512c0> priority: 625 Total Alternate 5]
                       [FigAlternateFilterTreeFilter <BitrateFilterTree:0x761bc236c0> priority:600]
    Hw==      5 ->  5: |--> Leaf: [PassthroughFilter <MonitorPassThoughFilter: 0x760921fa20> priority: 601 Total Alternate 5]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <MeasuredBitrateCap:0x7608ac0310> priority:550 MeasuredBitrate:75544777 bps handicap:1.00 rate:1.00 Cap:75544777 bps bitrateMeasure:Peak]
    Hw==      5 ->  5: |--> Leaf: [FigSimpleAlternateFilter <HighestRankingScore:0x7608acfd40> priority:460]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
                       |--> Leaf: [FigAlternateFilterTreeFilter <ProgressiveSwitchUpTree:0x761bc21e00> priority:530]
    Ag==      5 ->  1: |          |--> Leaf: [FigSimpleAlternateFilter <AggressiveWalkBack:0x7608aa3aa0> priority:530 peakbitrate 1892549, bandwidth 75544777]
    Ag==      1 ->  1: |          |--> Leaf: [FigSimpleAlternateFilter <MinimumRequiredPixelCount:0x7608a92370> priority:530 pixelCounts 0]
                       |          |~~> Fall: [PassthroughFilter <ProgressiveFallbackFilter: 0x76092305f0> priority: 601 Total Alternate 0]
    Ag==      1 ->  1: |--> Leaf: [FigSimpleAlternateFilter <FrameRateSwitchCap:0x760a68df80> priority:450 frameRateSwitchCapFilter]
    Ag==      1 ->  1: |--> Leaf: [FigSimpleAlternateFilter <PlaybackScoreAndBitRate:0x760a68cbd0> priority:400]
    Ag==      1 ->  1: |--> Leaf: [FigSimpleAlternateFilter <FinalSelectionHighestBitRate:0x760a68d180> priority:200]
  }
  Filtered Alternates[1]:
  {
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x761ca3ea00:I/VZU.01]
    <FigAlternate( 1):[0x761ba7ad00] [Peak/Avg 3343118/3236423] [AudioOnly] [AudioGroup audio-alac-stereo-96000-24] [alac] [StableID 88s6xnk2h]>
  }
LOG COMPLETE
"""#,
    ]

    /// The selection Music logged a millisecond after that record.
    static let selectionAtStepUp = #"""
<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: fpfs_ReportVariantSwitchStart: [0x760d49a000]: <0x7619992000> I/VZU.01: (131): starting switch up from [<FigAlternate( 2):[0x761ba7af80] [Peak/Avg 1892549/1793886] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] [StableID z1n2tq8f3]>] to [<FigAlternate( 1):[0x761ba7ad00] [Peak/Avg 3343118/3236423] [AudioOnly] [AudioGroup audio-alac-stereo-96000-24] [alac] [StableID 88s6xnk2h]>]
"""#

    /// The record Music logged for another item on macOS 27.3 at 16:40:40.108 on 2026-12-23, the first
    /// track after it was told to play: the `StartupScore` filter removed the 48 kHz and the 192 kHz
    /// stream and left the 256 kbit/s one, which is not lossless. Music chose the 48 kHz stream at
    /// 16:40:41.256 and the 192 kHz one at 16:40:42.350. Its decoder reported the first stream at
    /// 16:40:41.104 and 192 kHz at 16:40:49.577.
    static let chosenAtALossyStart: [String] = [
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
<FigAlternateSelectionBoss:0x7a9b8ff180 [filterCount 20] [alternateCount 13] [filteredAlternateCount 1] [mediaSelectionArrayCount 1]>
  Monitors:
  {
    [FigAlternateFilterMonitorForHDCP currentMaxProtectedHDCPLevel:-1 currentEPM:(null)]
    [FigAlternateFilterMonitorForNotification<0x7a9b90b280> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <PreferredVideoFormat:0x7a9aa310a0> priority:800]]
    [FigAlternateFilterMonitorForNotification<0x7a9b90b480> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <FrameRateBucketCap:0x7a9a971e30> priority:700]]
    [FigAlternateFilterMonitorForNotification<0x7a9b90b180> "DisplayVideoRangeChanged" state:1 currentFilter:[FigAlternateFilter <SupportedVideoRange:0x7a9a971ce0> priority:1000]]
    [FigAlternateFilterMonitorForNotification<0x7a8d4a9100> "PowerStateChanged" state:0 currentFilter:(null)]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    [FigAlternateFilterMonitorForNotification<0x7a9b5d9780> "StreamingRestrictions_RestrictionsChanged" state:0 currentFilter:(null)]
    [FigAlternateFilterMonitorForPlaybackBitrate lastMeasuredBitrate:0 ]
  }
  Filters:
  {
    To decode base64 encoded filter output, run:
    % B64="ENCODEDVALUE";python3 -c"import base64,sys;n=int.from_bytes(base64.b64decode(sys.argv[1]),'little');print([i for i in range(0,n.bit_length())if 0!=(n&(1<<i))])" $B64
    /x8=     13 -> 13: [FigSimpleAlternateFilter <AllowedCPC:0x7a9b8eb1e0> priority:1000 systemCPC:0x3]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <MediaValidation:0x7a9b8eb2c0> priority:1000 allowUnknownCodecs:NO]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <SupportedAudioFormat:0x7a9b8eb170> priority:1000 ac3IsDecodable:YES ec3IsDecodable:YES atmosIsDecodable:NO, ac3CanPassthrough:NO ec3CanPassthrough:NO, atmosCanPassthrough:NO]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <SuppressDoVi5Stereo:0x7a9b8eafb0> priority:1000]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <MediaValidationForStereoVideo:0x7a9b8eaf40> priority:1000 context:true]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <SuppressDoVi20Mono:0x7a9b8ead10> priority:1000]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <SupportedVideoRange:0x7a9a971ce0> priority:1000 mode:[SDR]]
    /x8=     13 -> 13: [FigMediaSelectionAudibleAlternateFilter <MediaSelectionAudible: 0x7a9b926b50> priority: 950 persistentIDs: 0]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <ScanModePreference:0x7a9b8ebc60> priority:881 contiguous]
                       [FigAlternateFilterTreeFilter <VideoLayoutPreference:0x7a8aa52180> priority:880]
    /x8=     13 -> 13: |--> Leaf: [FigSimpleAlternateFilter <VideoLayoutPreferenceMain:0x7a9b8eb090> priority:880 lowestplayable:Passthru]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    /x8=     13 -> 13: |--> Leaf: [FigSimpleAlternateFilter <VideoLayoutPreferenceDisc:0x7a9b8eb020> priority:880 lowestplayable:Passthru]
                       [FigAlternateFilterTreeFilter <AdvisoryDeviceCapabilityFilterTree:0x7a8aa51680> priority:879]
    /x8=     13 -> 13: |--> Leaf: [FigHDCPAlternateFilter <HDCP: 0x7a9b8fae90> priority: 879 hdcp0:Unknown hdcp1:Unknown]
    /x8=     13 -> 13: |--> Leaf: [FigSimpleAlternateFilter <AOCP:0x7a9b8ebf70> priority:879 aocp:0]
    /x8=     13 -> 13: [PassthroughFilter <EligibleCandidatesForPlaybackPassThrough: 0x7a9b8fabc0> priority: 877 Total Alternate 13]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <PreferVideoCodecsWithHardwareDecode:0x7a9b8eaca0> priority:876 context:<CFData 1 bytes 00>]
    /x8=     13 -> 13: [FigSimpleAlternateFilter <PreferredVideoFormat:0x7a9aa310a0> priority:800 preferredRange:SDR preferredFormat:Maximum]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
                       [FigAlternateFilterTreeFilter <CombinedAudioPreference:0x7a8aa510c0> priority:760]
                       |--> Leaf: [FigAlternateFilterTreeFilter <ImmersiveAudioFilterTree:0x7a8aa51640> priority:760]
    /x8=     13 -> 13: |          |--> Leaf: [FigSimpleAlternateFilter <EligibleLosslessAudio:0x7a9b8ebe20> priority:760]
    AAA=     13 ->  0: |          |--> Leaf: [FigSimpleAlternateFilter <ImmersiveAudioPreference:0x7a9b8ebe90> priority:760 channel usage:Immersive]
                       |          |--> Leaf: [FigSimpleAlternateFilter <PreferredAudioFormat:0x7a9b8ebf00> priority:750 preferredFormat:Maximum preferredMixableNumberOfChannels:2 ac3CanPassthrough:NO ec3CanPassthrough:NO atmosCanPassthrough:NO preferLossyEncodings:NO sampleRateContraints:none]
                       |          |~~> Fall: [FigAlternateFilterTreeFilter <StereoAudioFilterTree:0x7a8aa515c0> priority:760]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    /x8=     13 -> 13: |                     |--> Leaf: [FigSimpleAlternateFilter <EligibleLosslessAudio:0x7a9b8ebcd0> priority:760]
    egk=     13 ->  7: |                     |--> Leaf: [FigSimpleAlternateFilter <ImmersiveAudioPreference:0x7a9b8ebd40> priority:760 channel usage:Unknown]
    Sgk=      7 ->  5: |                     |--> Leaf: [FigSimpleAlternateFilter <PreferredAudioFormat:0x7a9b8ebdb0> priority:750 preferredFormat:Maximum preferredMixableNumberOfChannels:2 ac3CanPassthrough:NO ec3CanPassthrough:NO atmosCanPassthrough:NO preferLossyEncodings:NO sampleRateContraints:none]
    Sgk=      5 ->  5: [FigSimpleAlternateFilter <FrameRateBucketCap:0x7a9a971e30> priority:700 framerateBucketCap:60fpsBucket]
    Sgk=      5 ->  5: [FigSimpleAlternateFilter <PreferBestFormatForVideoRange:0x7a9a971dc0> priority:700 videoRange:SDR bestFormat:Unknown]
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    Sgk=      5 ->  5: [FigSimpleAlternateFilter <PreferExclusiveAudioPassthrough:0x7a9b8eb100> priority:639 context:<CFData 4 bytes 00000000>]
    Sgk=      5 ->  5: [PassthroughFilter <PlayerPassThroughFilter: 0x7a9b8fae40> priority: 625 Total Alternate 5]
                       [FigAlternateFilterTreeFilter <BitrateFilterTree:0x7a8aa51100> priority:600]
    Sgk=      5 ->  5: |--> Leaf: [PassthroughFilter <MonitorPassThoughFilter: 0x7a9b8fab20> priority: 601 Total Alternate 5]
    AgA=      5 ->  1: |--> Leaf: [FigSimpleAlternateFilter <StartupScore:0x7a9a971c70> priority:555 AudioOnly]
    AgA=      1 ->  1: |--> Leaf: [FigSimpleAlternateFilter <HighestRankingScore:0x7a9a9712d0> priority:460]
    AgA=      1 ->  1: |--> Leaf: [FigSimpleAlternateFilter <FinalSelectionHighestBitRate:0x7a9a971340> priority:200]
  }
  Alternates:
  {
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    <FigAlternate( 0):[0x7a88344000] [Peak/Avg 276552/259143] [AudioOnly] [AudioGroup audio-stereo-256-downmix] [mp4a.40.2] [StableID us7ap4a7e]>
    <FigAlternate( 1):[0x7a89ecf980] [Peak/Avg 271109/263885] [AudioOnly] [AudioGroup audio-stereo-256] [mp4a.40.2] [StableID 2ro0xkgyy]>
    <FigAlternate( 2):[0x7a883c0a00] [Peak/Avg 274790/258341] [AudioOnly] [AudioGroup audio-stereo-256-binaural] [mp4a.40.2] [StableID jzoq4lwd8]>
    <FigAlternate( 3):[0x7a88301e00] [Peak/Avg 5389712/5095579] [AudioOnly] [AudioGroup audio-alac-stereo-192000-24] [alac] [StableID 3rv4ggiwz]>
    <FigAlternate( 4):[0x7a88301b80] [Peak/Avg 772848/770154] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] [StableID ofrdnuj4e]>
    <FigAlternate( 5):[0x7a87824000] [Peak/Avg 452147/450154] [AudioOnly] [AudioGroup audio-atmos-2448] [ec-3] [StableID n3urwbgl2]>
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    <FigAlternate( 6):[0x7a87824280] [Peak/Avg 1773184/1585138] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] [StableID lq2rddsx3]>
    <FigAlternate( 7):[0x7a87824500] [Peak/Avg 138956/131770] [AudioOnly] [AudioGroup audio-stereo-128-downmix] [mp4a.40.2] [StableID reez22ztz]>
    <FigAlternate( 8):[0x7a87824780] [Peak/Avg 138868/132970] [AudioOnly] [AudioGroup audio-stereo-128] [mp4a.40.2] [StableID srwm3edr0]>
    <FigAlternate( 9):[0x7a87824a00] [Peak/Avg 138469/131317] [AudioOnly] [AudioGroup audio-stereo-128-binaural] [mp4a.40.2] [StableID gbz0vmhxc]>
    <FigAlternate(10):[0x7a87824c80] [Peak/Avg 77236/70251] [AudioOnly] [AudioGroup audio-HE-stereo-64-binaural] [mp4a.40.5] [StableID ygzkrbbsj]>
    <FigAlternate(11):[0x7a87824f00] [Peak/Avg 76457/70898] [AudioOnly] [AudioGroup audio-HE-stereo-64] [mp4a.40.5] [StableID ngy19acv4]>
"""#,
    #"""
<<HLS-FASB>> fasb_log: [0x7a9b8ff180:I/XON.01]
    <FigAlternate(12):[0x7a87825180] [Peak/Avg 78151/70664] [AudioOnly] [AudioGroup audio-HE-stereo-64-downmix] [mp4a.40.5] [StableID 1ih4kjpca]>
  }
  Filtered Alternates[1]:
  {
    <FigAlternate( 1):[0x7a89ecf980] [Peak/Avg 271109/263885] [AudioOnly] [AudioGroup audio-stereo-256] [mp4a.40.2] [StableID 2ro0xkgyy]>
  }
LOG COMPLETE
"""#
    ]

    /// The selection Music logged in the same millisecond, which names the item in full.
    static let selectionAtALossyStart = #"""
<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: fpfs_ReportVariantSwitchStart: [0x7a87cef400]: <0x7a89034000> I/XON.01: (3): starting switch up from [<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 1):[0x7a89ecf980] [Peak/Avg 271109/263885] [AudioOnly] [AudioGroup audio-stereo-256] [mp4a.40.2] [StableID 2ro0xkgyy]>]
"""#
}
