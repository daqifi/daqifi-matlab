function [seconds, clock] = ticksToSeconds(ticks, tickHz, clock)
%TICKSTOSECONDS Seconds since the first sample, from the board's 32-bit counter.
%   The counter starts again at 0 about every 102 seconds. CLOCK carries its last value to
%   the next call ([] for the first one).
if isempty(ticks)
    seconds = zeros(0, 1);
    return
end
ticks = ticks(:);
if isempty(clock)
    clock = struct('last', ticks(1), 'elapsed', 0);
end
steps = mod(diff([clock.last; ticks]), 4294967296);
back = steps > 4294967296 - 10 * tickHz;      % a sample a little older than the one before
steps(back) = steps(back) - 4294967296;
elapsed = clock.elapsed + cumsum(steps);
clock.last = ticks(end);
clock.elapsed = elapsed(end);
seconds = elapsed / tickHz;
end
