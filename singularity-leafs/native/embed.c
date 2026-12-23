#if defined(__clang__)
#pragma clang diagnostic ignored "-Wc23-extensions"
#endif

#if defined(__has_embed)

static const char commands[] = {
#embed "../../data/cheatsheet/commands.md"
    , 0
};

static const char tile_icon[] = {
#embed "../../resources/icons/leaf-tile-drag-symbolic.svg"
    , 0
};

#else

static const char commands[] = "";
static const char tile_icon[] = "";

#endif

#if defined(__has_include)
#if __has_include(<leafs-develop.h>)
#include <leafs-develop.h>
#endif
#endif

const char *
leafs_embedded_data(int which)
{
    if (which == 1)
        return tile_icon;
    return commands;
}

int
leafs_is_develop(void)
{
#ifdef LEAFS_DEVELOP
    return 1;
#else
    return 0;
#endif
}
