using PluuuPlayer.Core;
using Xunit;

namespace PluuuPlayer.Tests;

public class ImageStoreTests
{
    [Fact]
    public async Task BrokenImageAddressReturnsNoPicture()
    {
        Assert.Null(await ImageStore.Take("https://[", 160));
    }
}
