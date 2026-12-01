using System;
using System.Numerics;

namespace PartyQuest.Sim
{
    /// <summary>
    /// The four cardinal directions clockwise from north (+X east, +Y south).
    /// </summary>
    public enum Cardinal
    {
        North = 0,
        East = 1,
        South = 2,
        West = 3,
    }

    /// <summary>
    /// Conversions on <see cref="Cardinal"/> directions.
    /// </summary>
    public static class Direction
    {
        public static Cardinal Opposite(Cardinal side) => side switch
        {
            Cardinal.North => Cardinal.South,
            Cardinal.South => Cardinal.North,
            Cardinal.West => Cardinal.East,
            Cardinal.East => Cardinal.West,
            _ => throw new ArgumentOutOfRangeException(nameof(side), side, null),
        };

        public static Vector2 ToVector(Cardinal side) => side switch
        {
            Cardinal.North => new Vector2(0f, -1f),
            Cardinal.South => new Vector2(0f, 1f),
            Cardinal.West => new Vector2(-1f, 0f),
            Cardinal.East => new Vector2(1f, 0f),
            _ => throw new ArgumentOutOfRangeException(nameof(side), side, null),
        };
    }
}
