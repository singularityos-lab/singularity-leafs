#pragma clang diagnostic ignored "-Wc23-extensions"

static const char commands[] = {
#embed "../../data/cheatsheet/commands.md"
    , 0
};

static const char tile_icon[] = {
#embed "../../resources/icons/leaf-tile-drag-symbolic.svg"
    , 0
};

const char *
leafs_embedded_data(int which)
{
    if (which == 1)
        return tile_icon;
    return commands;
}
