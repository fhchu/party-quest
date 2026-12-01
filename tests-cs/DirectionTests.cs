using System.Numerics;
using PartyQuest.Sim;
using Xunit;

namespace PartyQuest.Tests;

public sealed class DirectionTests
{
    [Theory]
    [InlineData(Cardinal.North, Cardinal.South)]
    [InlineData(Cardinal.South, Cardinal.North)]
    [InlineData(Cardinal.West, Cardinal.East)]
    [InlineData(Cardinal.East, Cardinal.West)]
    public void OppositeReturnsFacingSide(Cardinal side, Cardinal expected)
    {
        Assert.Equal(expected, Direction.Opposite(side));
    }

    [Theory]
    [InlineData(Cardinal.North, 0f, -1f)]
    [InlineData(Cardinal.South, 0f, 1f)]
    [InlineData(Cardinal.West, -1f, 0f)]
    [InlineData(Cardinal.East, 1f, 0f)]
    public void ToVectorReturnsUnitAxis(Cardinal side, float expectedX, float expectedY)
    {
        Assert.Equal(new Vector2(expectedX, expectedY), Direction.ToVector(side));
    }
}
