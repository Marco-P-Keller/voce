import Foundation

/// Simple, easy-to-say words for suggested spoken keys. Five random words
/// from a list of 256 give about 40 bits, stretched further by Argon2id.
enum Wordlist {
    static let english = """
    acorn amber anchor apple arrow aspen atlas autumn badger bamboo banjo basil beacon berry bison blanket blossom bonfire breeze brook bubble cactus camel candle canoe canyon carrot castle cedar cherry chess cinema citrus clover cobalt comet copper coral cotton crane crayon cricket crystal cupcake dancer delta denim desert diesel dolphin domino dragon dune eagle echo ember emerald falcon feather fern fiddle fig firefly fjord flame flute forest fossil fox galaxy garden garlic gecko ginger glacier globe goose granite grape gravel guitar harbor harvest hazel hedgehog helmet heron honey horizon husky iceberg igloo indigo island ivory jacket jaguar jasmine jelly jungle kayak kettle kiwi koala lagoon lantern lava lemon lily lime lizard llama lobster lotus magnet mango maple marble meadow melon meteor mint mirror monsoon moose mosaic moss mountain mustard nectar needle nest noodle nutmeg oasis ocean olive onion opal orbit orchid otter owl paddle panda papaya parrot peach pebble pepper piano pickle pigeon pillow pine pirate planet plum poem pony poppy prism pumpkin puzzle quartz quill rabbit radar rainbow raven reef ribbon river robin rocket rose ruby saddle saffron salmon sandal satin scarf seal shadow shell sierra silver sketch sled snow sonar sparrow spice spiral sponge spruce squid star storm summit sunset swan tango teapot temple thistle thunder tiger timber toast tomato topaz torch tulip tundra turtle tuxedo umbrella valley vanilla velvet violet volcano waffle walnut walrus wave willow window winter wizard wolf yacht yogurt zebra zephyr zigzag
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    static let german = """
    adler ahorn ampel anker apfel birne blitz blume boot brezel brief brunnen burg butter dach dachs delfin donner drache dschungel efeu eiche eimer eisberg elch erdbeere esel eule fackel falke farn feder fels fenster fichte flamme floh flöte fluss fohlen forelle frosch fuchs gans garten geige gipfel glocke gold gras grille gurke hafen hagel hamster harfe hase heide himbeere hirsch honig horn hummel igel insel jacke jaguar kaktus kamel kanu karotte kastanie katze kerze kiesel kirsche kiwi klee koala komet koralle kran krone kugel kupfer lachs lagune lampe laterne lava lerche libelle linde lotus löwe luchs magnet mais mango marmor meer melone mohn mond moos möwe muschel nebel nelke nest nuss oase ofen olive orange orchidee otter palme panda papagei pfau pfeffer pferd pilz pinguin planet pony quelle rabe radio rakete regen reh rose rubin sand sattel schal schiff schnee schwan see segel silber sonne spatz spiegel stern storch strand sturm tal tanne teich tiger tomate topas tulpe turm uhu vanille veilchen vogel vulkan wal wald walnuss welle wiese wind wolke wolf zebra zeder zimt zitrone zwiebel
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    static func suggestion(words: Int = 5) -> String {
        let list = Locale.current.language.languageCode?.identifier == "de" ? german : english
        var rng = SystemRandomNumberGenerator()
        return (0..<words).map { _ in list.randomElement(using: &rng)! }.joined(separator: " ")
    }
}
