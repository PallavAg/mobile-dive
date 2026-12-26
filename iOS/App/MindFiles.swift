/// Written by Tools/pack-mind.py. What the on-phone model consists of, laid end
/// to end, and the parts it is downloaded in.
enum MindFiles {
    static let release = "https://github.com/PallavAg/mobile-dive/releases/download/on-device-model-1/"
    /// Every part but the last holds this much once unpacked.
    static let size = 268435456
    static let files: [(path: String, size: Int)] = [
        ("eye.aimodel/main.hash", 32),
        ("eye.aimodel/main.mlirb", 667998671),
        ("eye.aimodel/metadata.json", 105),
        ("mind/metadata.json", 718),
        ("mind/sico4b_pic.aimodel/main.hash", 32),
        ("mind/sico4b_pic.aimodel/main.mlirb", 2426466703),
        ("mind/sico4b_pic.aimodel/metadata.json", 105),
        ("mind/tokenizer/chat_template.jinja", 7756),
        ("mind/tokenizer/tokenizer.json", 19989325),
        ("mind/tokenizer/tokenizer_config.json", 1165),
    ]
    static let parts: [(name: String, size: Int, sha: String)] = [
        ("part00.lzfse", 210651330, "066f826f110a916af4644d9be56b6d057724e314f90b26610e3317f6225865b0"),
        ("part01.lzfse", 208195739, "ea90f2bb6078937d8160c4df9bd4d28747c987def403802338cebf27e57c989f"),
        ("part02.lzfse", 228753013, "cdf5ff50255aa0ca43430d7e6d09055ce86bc5d4d45be4d3c35913a39605d872"),
        ("part03.lzfse", 252334277, "96e573ef54a60a90d0ad35ab5a6956e789d64fa8eb8111f3dd4ea533eae52a41"),
        ("part04.lzfse", 251189785, "7854673d56a8fc746b7fb1db15162e960e03765640d7091387cbd06a00534f1b"),
        ("part05.lzfse", 251266685, "a0fb6289412d824a250e6eeffaf0b6053e08812e92c0f5c0aab90b88afdce021"),
        ("part06.lzfse", 252440161, "605e70b1b86a19bd9edebb522d55ffa1875cbe4c166546be06b65df2f1ed5dac"),
        ("part07.lzfse", 253252464, "71a06853262b145933f4dc18d08348554280441ef91fb1506b3ab2226c458838"),
        ("part08.lzfse", 253265292, "424386043a9adcf6aa649a2b27a9f1ba30c0af996e12d05658a6a4c2e78fd7e7"),
        ("part09.lzfse", 191460172, "552fb216176c713dd346d96e7b049ad82f4cb557ffa17f8099783f0ce985d762"),
        ("part10.lzfse", 181564069, "fdd9d184ac8c1c517d2037595ce52b8b076bbdf6f2299504961074ab2a1223b3"),
        ("part11.lzfse", 99208834, "b459ce70acd46c4ca6263291149cb83580847714996ad554b8737864ecf71158"),
    ]
}
