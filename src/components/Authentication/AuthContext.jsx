import React, { createContext, useState, useEffect, useContext } from 'react';
import { supabase } from '../../services/neonClient.js';
import { authApi } from '../../services/authApi.js';

const AuthContext = createContext();

export const useAuth = () => useContext(AuthContext);

export const AuthProvider = ({ children }) => {
    const [user, setUser] = useState(null);
    const [loading, setLoading] = useState(true);

    useEffect(() => {
        // Get the current session on mount. Never leave the app
        // stuck on "Loading..." if the session check hangs/fails.
        const safetyTimer = setTimeout(() => setLoading(false), 8000);
        supabase.auth.getSession()
            .then(({ data: { session } }) => {
                setUser(session?.user ?? null);
            })
            .catch((err) => console.error('Session check failed:', err))
            .finally(() => {
                clearTimeout(safetyTimer);
                setLoading(false);
            });

        // Listen for login/logout events
        const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
            setUser(session?.user ?? null);
            setLoading(false);
        });

        return () => {
            clearTimeout(safetyTimer);
            subscription.unsubscribe();
        };
    }, []);

    const login = async (email, password) => {
        const result = await authApi.login(email, password);
        // Update nav immediately; do not rely solely on
        // onAuthStateChange firing.
        if (result?.user) setUser(result.user);
        return result;
    };

    const register = async (name, email, password) => {
        const result = await authApi.register(name, email, password);
        if (result?.user && result?.token) setUser(result.user);
        return result;
    };

    const logout = async () => {
        await authApi.logout();
        setUser(null);
    };

    return (
        <AuthContext.Provider value={{ user, login, register, logout, loading }}>
            {children}
        </AuthContext.Provider>
    );
};
