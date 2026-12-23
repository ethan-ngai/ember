/** Every word on the page. Facts must match the app; see the README and `apps/macos`. */

const repository = 'https://github.com/ethan-ngai/ember';

export const links = {
  repository,
  /** Not there yet: the first release has to add both. */
  download: `${repository}/releases/latest/download/Ember.dmg`,
  releases: `${repository}/releases`,
  license: `${repository}/blob/main/LICENSE`,
  contributing: `${repository}/blob/main/CONTRIBUTING.md`,
  issues: `${repository}/issues`,
};

export const copy = {
  meta: {
    title: 'Ember: dim your MacBook keyboard below the minimum',
    description: 'Free Mac app that dims your MacBook keyboard backlight below the macOS minimum, without flicker. Adjust it from the menu bar or with the brightness keys.',
    /** Describes `preview.jpg`. */
    preview: 'Ember’s home page: “Dimmer keys for dark rooms.” above a backlit MacBook keyboard.',
  },
  missing: { title: 'Page not found | Ember', heading: 'Page not found.', action: 'Go to the home page' },
  nav: { source: 'GitHub', action: 'Download', skip: 'Skip to content' },
  panel: { toggle: 'Dimming', slider: 'Keyboard brightness' },
  hero: {
    title: ['Dimmer keys', 'for dark rooms.'],
    text: 'Ember dims your MacBook keyboard backlight below the macOS minimum, right from the menu bar.',
    action: 'Download for macOS',
    source: 'View on GitHub',
    picture: 'A MacBook keyboard with its backlight on in a dark room',
  },
  levels: {
    title: 'Just enough light to see the keys.',
    text: 'Choose from dozens of levels below the macOS minimum, down to about 2% of that light.',
    chart: 'Brightness step',
    picks: { faint: 'Faint', dim: 'Dim', soft: 'Soft', minimum: 'macOS minimum' },
    step: 'Step',
    share: 'of the light at the macOS minimum',
    off: 'Backlight off',
    minimum: 'The lowest brightness macOS can hold.',
    native: 'Within the standard macOS range.',
    whole: 'Full brightness range',
    range: 'Ember’s range',
  },
  steady: {
    title: 'Steady light without flicker.',
    text: 'As macOS fades the backlight to off, it passes through brightness levels below its minimum. At the level you choose, Ember slows the fade and keeps reversing it before the keys get even one step brighter or dimmer.',
    fade: 'macOS fade',
    light: 'Keyboard backlight',
    above: 'One step brighter',
    below: 'One step dimmer',
  },
  shortcuts: {
    title: 'Adjust the backlight as you type.',
    text: 'Hold Shift and press a brightness key. Add Control for finer steps, or record your own shortcuts.',
    note: 'Brightness keys require Accessibility access.',
    dimmer: 'Dimmer',
    brighter: 'Brighter',
  },
  automation: {
    title: 'Dim the keys automatically.',
    text: 'Set a brightness for Dark Mode or schedule dimming for specific hours.',
  },
  idle: {
    title: 'Turn off the backlight when idle.',
    text: 'Choose how long the keys stay lit, from 5 seconds to 5 minutes. Type or move the pointer to bring the light back.',
  },
  questions: {
    title: 'Common questions',
    items: [
      { question: 'Which Macs does it work on?', answer: 'Apple Silicon MacBooks with a backlit keyboard running macOS 14 or later.' },
      { question: 'Can I still use Control Center?', answer: 'Yes. Ember steps aside when you adjust keyboard brightness in Control Center.' },
      { question: 'What happens when I quit?', answer: 'Ember restores your previous keyboard brightness.' },
      { question: 'Is it open source?', answer: 'Yes, under the GNU Affero General Public License v3.0 (AGPL-3.0).' },
      { question: 'How much CPU and memory does it use?', answer: 'Very little, even while keeping your keys dim.' },
    ],
    license: 'License on GitHub',
    performance: {
      cpu: { value: '0.02%', label: 'of one CPU core' },
      memory: { value: '24 MB', label: 'of memory' },
      /** Names the whole field of dots; the orange one is `memory`. */
      total: '16 GB',
      note: 'Measured on an M5 Pro MacBook Pro.',
    },
  },
  install: {
    title: 'Download Ember',
    text: 'Free and open source. For Apple Silicon MacBooks on macOS 14 or later.',
    action: 'Download for macOS',
    source: 'View on GitHub',
    brew: 'Or install with Homebrew',
    command: 'brew install --cask ethan-ngai/tap/ember',
    copy: 'Copy command',
    copied: 'Copied',
    releases: 'All releases',
  },
  footer: { source: 'Source', contributing: 'Contributing', issues: 'Report a problem', license: 'License', copyright: '© 2026 Ethan Ngai' },
};
