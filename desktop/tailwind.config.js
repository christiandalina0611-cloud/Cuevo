/** @type {import('tailwindcss').Config} */
export default {
  content: ['./index.html', './src/**/*.{js,ts,jsx,tsx}'],
  theme: {
    extend: {
      colors: {
        canvas: '#141214',
        surface: '#1E1B1E',
        elevated: '#282328',
        snackbar: '#241F24',
        notice: '#2A1E16',
        ink: {
          primary: '#F7F3EE',
          bright: '#FFFDF9',
          muted: '#A99FA6',
        },
        peach: {
          DEFAULT: '#F7B28B',
          ink: '#1A1412',
        },
        mint: '#A7D7C5',
        lavender: '#C8B6FF',
        blush: '#F4A5AE',
        coral: '#F26B6B',
      },
      fontFamily: {
        sans: ['"Plus Jakarta Sans"', 'Inter', 'system-ui', '-apple-system', 'sans-serif'],
      },
      borderRadius: {
        card: '24px',
        inner: '18px',
      },
    },
  },
  plugins: [],
}
