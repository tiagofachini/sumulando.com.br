import React from 'react';
import { Navigate, Outlet } from 'react-router-dom';
import { useAuth } from '@/contexts/SupabaseAuthContext';

// Acesso ao painel exige sessão do Supabase Auth com app_metadata.role = 'admin'.
// O banco aplica a mesma regra (public.is_admin()), então esta checagem é só de navegação.
const ProtectedRoute = () => {
  const { user, loading } = useAuth();

  if (loading) {
    return null;
  }

  if (user?.app_metadata?.role !== 'admin') {
    return <Navigate to="/admfachini" replace />;
  }

  return <Outlet />;
};

export default ProtectedRoute;
