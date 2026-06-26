<script lang="ts">
	import { supabase } from '$lib/supabaseClient';

	let status = $state<'idle' | 'checking' | 'ok' | 'error'>('idle');
	let message = $state('');

	async function checkConnection() {
		status = 'checking';
		// A trivial auth call that succeeds whenever the project is reachable.
		const { error } = await supabase.auth.getSession();
		if (error) {
			status = 'error';
			message = error.message;
		} else {
			status = 'ok';
			message = 'Connected to Supabase 🎉';
		}
	}
</script>

<main class="mx-auto flex min-h-screen max-w-2xl flex-col items-center justify-center gap-6 p-8 text-center">
	<h1 class="text-4xl font-bold tracking-tight">LabMate</h1>
	<p class="text-gray-500">SvelteKit + Supabase monorepo is up and running.</p>

	<button
		onclick={checkConnection}
		class="rounded-lg bg-emerald-600 px-5 py-2.5 font-medium text-white transition hover:bg-emerald-700 disabled:opacity-50"
		disabled={status === 'checking'}
	>
		{status === 'checking' ? 'Checking…' : 'Test Supabase connection'}
	</button>

	{#if message}
		<p class={status === 'error' ? 'text-red-600' : 'text-emerald-600'}>{message}</p>
	{/if}
</main>
