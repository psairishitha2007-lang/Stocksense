import { createClient as createSupabaseSdkClient } from '@supabase/supabase-js'

export function initializeSupabaseClient(env = import.meta.env ?? {}, clientFactory = createSupabaseSdkClient) {
  const supabaseUrl = typeof env.VITE_SUPABASE_URL === 'string' ? env.VITE_SUPABASE_URL.trim() : ''
  const supabaseAnonKey = typeof env.VITE_SUPABASE_ANON_KEY === 'string' ? env.VITE_SUPABASE_ANON_KEY.trim() : ''

  const missingVariables = [
    !supabaseUrl && 'VITE_SUPABASE_URL',
    !supabaseAnonKey && 'VITE_SUPABASE_ANON_KEY',
  ].filter(Boolean)

  if (missingVariables.length) {
    const detail = `Missing ${missingVariables.join(' and ')}`
    return {
      client: null,
      error: `Supabase authentication is not configured. ${detail} in the active project root's .env.local file, then restart Vite.`,
    }
  }

  try {
    const url = new URL(supabaseUrl)
    if (!['http:', 'https:'].includes(url.protocol) || !url.host) {
      throw new Error('invalid protocol or host')
    }

    return {
      client: clientFactory(supabaseUrl, supabaseAnonKey, {
        auth: {
          autoRefreshToken: true,
          detectSessionInUrl: true,
          persistSession: true,
        },
      }),
      error: '',
    }
  } catch (error) {
    return {
      client: null,
      error: `Supabase could not be initialized. Check VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY in the active project root's .env.local file. ${error.message}`,
    }
  }
}

const supabaseConfiguration = initializeSupabaseClient()

export const supabase = supabaseConfiguration.client
export const supabaseConfigError = supabaseConfiguration.error
