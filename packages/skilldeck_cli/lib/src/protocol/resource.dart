/// Product availability shared by the desktop App and its bundled CLI.
const resourceLibraryEnabled = false;

const resourceKinds = {'logo', 'image', 'font', 'color', 'text', 'document'};

const resourceFailureMessages = {
  'resourceNotFound': 'No matching Resource in SkillDeck. Ask the person to add it in SkillDeck, then try again.',
  'ambiguousResource':
      'More than one Resource has this name. Use one of these ids:',
  'invalidName': 'The name must be 1 to 80 characters.',
  'invalidTags': 'Use at most 16 different tags of 1 to 32 characters.',
  'invalidValue': 'This value is not valid for this kind of Resource.',
  'unsupportedFileType':
      'SkillDeck does not accept this file type for this kind of Resource.',
  'fileTooLarge': 'The file is larger than 50 MB.',
  'resourceUnavailable': 'SkillDeck could not read or write the Resource Library. Try again later.',
};
