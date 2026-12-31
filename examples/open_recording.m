% Open a recording from the SD card, and find the strongest frequency at its first input.
rec = daqifi.readLog("log_20261227_205346.bin");
fprintf('%d samples of %s at %g Hz, %d missing.\n', ...
    numel(rec.time), strjoin(rec.names, ', '), rec.rate, rec.missing);

v = rec.data(:, 1);
v = v - mean(v);
n = numel(v);
strength = abs(fft(v)) / n * 2;
frequency = (0:n - 1)' * rec.rate / n;
half = 1:floor(n / 2);
[~, k] = max(strength(half));
fprintf('The strongest frequency is %.2f Hz.\n', frequency(k));

plot(frequency(half), strength(half))
xlabel('Frequency (Hz)')
ylabel('Amplitude (V)')
