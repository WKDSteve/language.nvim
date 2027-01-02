-- The program that opens a .docx on this Windows machine: Word, else LibreOffice, by its usual install path; nil
-- when there is neither. Loaded with `dofile` by translate-office-real.sheet.lua, in `requires` too.
for _, path in ipairs({
  "C:/Program Files/Microsoft Office/root/Office16/WINWORD.EXE",
  "C:/Program Files (x86)/Microsoft Office/root/Office16/WINWORD.EXE",
  "C:/Program Files/LibreOffice/program/soffice.exe",
  "C:/Program Files (x86)/LibreOffice/program/soffice.exe",
}) do
  if vim.uv.fs_stat(path) then
    return path
  end
end
return nil
