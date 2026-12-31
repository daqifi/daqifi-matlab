function tt = toTimetable(rec)
%TOTIMETABLE Convert a recording to a MATLAB timetable.
%   TT = daqifi.toTimetable(REC) takes what daqifi.readLog or a daqifi.Board returned. The
%   timetable has one variable for each input, and one for each digital line, DIO0 to DIO15,
%   when the lines were recorded.
%
%   Example:
%       tt = daqifi.toTimetable(daqifi.readLog("log.bin"));
%       stackedplot(tt)
%
%   See also daqifi.readLog, daqifi.Board.
data = rec.data;
names = matlab.lang.makeUniqueStrings(matlab.lang.makeValidName(rec.names));
if ~isempty(rec.digital)
    data = [data, rec.digital];
    names = [names, arrayfun(@(k) sprintf('DIO%d', k), 0:15, 'UniformOutput', false)];
end
tt = array2timetable(data, 'RowTimes', seconds(rec.time), 'VariableNames', names);
units = repmat({''}, 1, numel(names));
units(1:numel(rec.names)) = {rec.unit};
tt.Properties.VariableUnits = units;
end
